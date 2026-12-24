import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';
import 'package:pos_flutter/application/commands/articulos/crear_articulo_command.dart';
import 'package:pos_flutter/application/commands/articulos/crear_articulo_variante_command.dart';
import 'package:pos_flutter/application/commands/clientes/crear_cliente_command.dart';
import 'package:pos_flutter/application/commands/customer_cards/save_loyalty_program_command.dart';
import 'package:pos_flutter/application/commands/caja/abrir_caja_command.dart';
import 'package:pos_flutter/application/commands/ventas/agregar_producto_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/actualizar_producto_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/cambiar_precio_linea_venta_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/cambiar_tarifa_venta_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/confirmar_venta_command.dart';
import 'package:pos_flutter/application/commands/ventas/prepare_sale_adjustment.dart';
import 'package:pos_flutter/application/commands/ventas/registrar_devolucion_venta_command.dart';
import 'package:pos_flutter/application/commands/ventas/anular_venta_command.dart';
import 'package:pos_flutter/application/edicion_masiva/cambio_explicito.dart';
import 'package:pos_flutter/application/sync/exceptions/sync_push_exception.dart';
import 'package:pos_flutter/application/sync/payloads/devolucion_venta_registrada_payload.dart';
import 'package:pos_flutter/application/sync/payloads/venta_anulada_payload.dart';
import 'package:pos_flutter/application/sync/payloads/venta_confirmada_payload.dart';
import 'package:pos_flutter/application/sync/models/sync_event.dart';
import 'package:pos_flutter/application/sync/sync_health_service.dart';
import 'package:pos_flutter/data/local/drift/drift_confirmed_sale_store.dart';
import 'package:pos_flutter/data/repositories/confirmed_sale_repository_impl.dart';
import 'package:pos_flutter/domain/articulos/sale_configuration.dart';
import 'package:pos_flutter/domain/customer_cards/loyalty_program.dart';
import 'package:pos_flutter/domain/inventario/inventory_unit_ids.dart';
import 'package:pos_flutter/presentation/pages/informes/models/report_period.dart';
import 'package:pos_flutter/presentation/pages/informes/models/sales_reports_calculator.dart';
import '../support/line_pricing_s5_terminal.dart';
import 'package:pos_flutter/data/repositories/customer_account_repository_impl.dart';
import 'package:pos_flutter/data/repositories/sale_adjustment_repository_impl.dart';
import 'package:pos_flutter/presentation/pages/caja/models/sale_receipt_display.dart';

// Sends a real HTTP request and consumes the real committed response before
// simulating its loss. No handler, acceptance or network response is mocked.
class _LosePushResponse extends http.BaseClient {
  final real = http.Client();
  bool lost = false;
  final sentTypes = <String>[];
  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (request.url.path.endsWith('/sync/push') && request is http.Request) {
      final body = jsonDecode(request.body) as Map;
      sentTypes.addAll(
        (body['events'] as List).map((e) => e['event_type'] as String),
      );
    }
    final response = await real.send(request);
    if (request.url.path.endsWith('/sync/push') && !lost) {
      lost = true;
      await response.stream.drain<void>();
      throw const SocketException('S5 response lost after real HTTP commit');
    }
    return response;
  }

  @override
  void close() => real.close();
}

void main() {
  final input = Platform.environment['POS_LINE_S5_HTTP'];
  final skip = input == null
      ? 'Requires dedicated S5 PostgreSQL/HTTP harness'
      : false;
  final info = input == null
      ? <String, dynamic>{}
      : jsonDecode(File(input).readAsStringSync()) as Map<String, dynamic>;
  final url = info['url'] as String?;
  final bridge = info['bridge'] as String?;
  const uuid = Uuid();
  final oldWarnings = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);
  tearDownAll(
    () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = oldWarnings,
  );
  Future<Map<String, dynamic>> serverRows() async =>
      jsonDecode((await http.get(Uri.parse('$bridge/evidence'))).body)
          as Map<String, dynamic>;
  Future<void> sync(LinePricingS5Terminal h) async {
    for (
      var i = 0;
      i < 20 && (await h.history.pendingEvents()).isNotEmpty;
      i++
    ) {
      final pre = await h.preflight(url!).preflightPendingEvents();
      if (pre.requiresFullPullBeforePush) {
        await h.pull(url).pullAvailableEvents();
        await h.preflight(url).revalidatePendingEvents();
      }
      final result = await h.push(url).pushPendingEvents();
      expect(
        result.rejected,
        0,
        reason: (await h.storedEvents())
            .where((e) => e.deliveryStatus == 'rejected')
            .map((e) => e.rejectionReason)
            .join(';'),
      );
      expect(result.conflicts, 0);
      await h.pull(url).pullAvailableEvents(limit: 2);
    }
    expect(await h.history.pendingEvents(), isEmpty);
  }

  Future<Map<String, dynamic>> duplicate(SyncEvent e) async {
    final r = await http.post(
      Uri.parse('$url/sync/push'),
      headers: {'Content-Type': 'application/json'},
      body: jsonEncode({
        'device_id': e.deviceId,
        'events': [e.toPushJson()],
      }),
    );
    expect(r.statusCode, 201, reason: r.body);
    return Map<String, dynamic>.from(
      (jsonDecode(r.body)['results'] as List).single as Map,
    );
  }

  for (final method in ['cash', 'transfer', 'credit']) {
    test(
      'S5 HTTP $method late mixed v3, lost response, second terminal, cumulative returns and void',
      () async {
        expect(Uri.parse(url!).host, '127.0.0.1');
        expect(info['database'], 'pos_nest_test_line_s5');
        final directory = Directory(
          '${File(input!).parent.path}/$method-${uuid.v4()}',
        )..createSync(recursive: true);
        final device = 'A-${uuid.v4()}';
        var a = LinePricingS5Terminal(directory, device, url);
        final b = LinePricingS5Terminal(directory, 'B-${uuid.v4()}', url);
        addTearDown(() async {
          await a.dispose();
          await b.dispose();
        });
        await http.post(Uri.parse('$bridge/capability/off'));
        final beforeCapability = await SyncHealthService(
          endpointConfig: a.endpoint,
          capabilityStore: a.capabilities,
        ).check();
        expect(beforeCapability.capabilities, contains('offer_pricing_v2'));
        expect(
          beforeCapability.capabilities,
          isNot(contains('line_pricing_v1')),
        );
        await expectLater(a.gate().requireCompatible(), throwsStateError);
        await http.post(Uri.parse('$bridge/capability/on'));
        final accredited = await SyncHealthService(
          endpointConfig: a.endpoint,
          capabilityStore: a.capabilities,
        ).check();
        expect(
          accredited.capabilities,
          containsAll(['offer_pricing_v2', 'line_pricing_v1']),
        );
        await a.gate().requireCompatible();
        await expectLater(
          a.gate(readers: false).requireCompatible(),
          throwsStateError,
        );
        a.endpoint.updateFromInput('http://127.0.0.1:1');
        await expectLater(a.gate().requireCompatible(), throwsStateError);
        a.endpoint.updateFromInput(url);
        await a
            .gate()
            .requireCompatible(); // prior durable endpoint accreditation, no HTTP.
        await a.cardCommands.saveProgram(
          SaveLoyaltyProgramCommand(
            program: LoyaltyProgram(
              name: 'S5',
              rateMicros: 1000000,
              targetPoints: 100,
              benefit: 'S5',
            ),
            base: await a.cards.program(),
          ),
        );
        final customer = await a.clients.crearCliente(
          const CrearClienteCommand(nombre: 'Cliente S5'),
        );
        Future<String> create(bool measured) async {
          await a.commands.crearArticulo(
            CrearArticuloCommand.conVariantes(
              nombre:
                  'S5 $method ${measured ? 'medido' : 'piezas'} ${uuid.v4()}',
              saleConfiguration: measured
                  ? MeasuredSaleConfiguration(
                      saleUnitId: InventoryUnitIds.kilogram,
                      priceReferenceQuantityAtomic: 1000,
                    )
                  : const UnitSaleConfiguration(),
              variantes: [
                CrearArticuloVarianteCommand(
                  nombre: null,
                  precioVenta: measured ? '120' : '12',
                  costoEstandar: measured ? '60' : '6',
                  offerPrice: CambioExplicito.establecer(measured ? '80' : '5'),
                  inventoryUnitId: measured
                      ? InventoryUnitIds.kilogram
                      : InventoryUnitIds.piece,
                  initialStockQuantity: measured ? '10' : '100',
                ),
              ],
            ),
          );
          return (await a.db.select(a.db.products).get()).last.id;
        }

        final piece = await create(false), measured = await create(true);
        Future<void> update(
          LinePricingS5Terminal h,
          String id, {
          required bool later,
        }) async {
          final p = (await h.products.findProductById(id))!;
          final v = (await h.products.snapshot(id)).variantes.single;
          final m = id == measured;
          await h.commands.actualizarArticulo(
            productId: id,
            baseEventId: p.lastEventId!,
            variantIds: [v.id],
            command: CrearArticuloCommand.conVariantes(
              nombre: 'S5 catálogo ${uuid.v4()}',
              saleConfiguration: p.saleConfiguration,
              variantes: [
                CrearArticuloVarianteCommand(
                  nombre: null,
                  precioVenta: later
                      ? '200'
                      : m
                      ? '100'
                      : '10',
                  costoEstandar: later
                      ? '99'
                      : m
                      ? '60'
                      : '6',
                  offerPrice: CambioExplicito.establecer(
                    later
                        ? '150'
                        : m
                        ? '80'
                        : '5',
                  ),
                  inventoryUnitId: m
                      ? InventoryUnitIds.kilogram
                      : InventoryUnitIds.piece,
                  existingInventoryItemId: v.inventoryItemId,
                ),
              ],
            ),
          );
        }

        // Separate price history from original inventory configuration before capture.
        await update(a, piece, later: false);
        await update(a, measured, later: false);
        await a.cash.abrir(
          AbrirCajaCommand(sessionId: uuid.v4(), openingMinor: 100000),
        );
        a.config.update(a.config.config.copyWith(cashEnabled: true));
        await sync(a);
        await b.pull(url).pullAvailableEvents(limit: 2);
        final pv = (await a.products.snapshot(piece)).variantes.single;
        final mv = (await a.products.snapshot(measured)).variantes.single;
        Future<String> add(String variant, {String? quantity}) async {
          await a.drafts.agregar(
            AgregarProductoBorradorCommand(
              variantId: variant,
              measuredQuantity: quantity,
              expectedUnitId: quantity == null
                  ? null
                  : InventoryUnitIds.kilogram,
            ),
          );
          final d = (await a.db.saleDao.findDraft(
            a.context.userId,
            a.context.deviceId,
          ))!;
          return (await a.db.saleDao.items(d.id)).last.id;
        }

        Future<void> toggle(String mode) async {
          final d = (await a.db.saleDao.findDraft(
            a.context.userId,
            a.context.deviceId,
          ))!;
          await a.drafts.cambiarTarifa(
            CambiarTarifaVentaBorradorCommand(
              operationId: uuid.v4(),
              saleId: d.id,
              pricingMode: mode,
              expectedVersion: d.version,
              expectedDraftEventId: d.lastEventId,
              expectedTotalMinor: d.totalMinor,
            ),
          );
        }

        Future<void> price(String id, String action, {int? value}) async {
          final d = (await a.db.saleDao.findDraft(
            a.context.userId,
            a.context.deviceId,
          ))!;
          final l = (await a.db.saleDao.items(
            d.id,
          )).singleWhere((l) => l.id == id);
          final service = a.prices();
          final intent = service.preparar(
            CambiarPrecioLineaVentaBorradorCommand(
              operationId: uuid.v4(),
              saleId: d.id,
              saleItemId: id,
              expectedVersion: d.version,
              expectedDraftEventId: d.lastEventId!,
              expectedTotalMinor: d.totalMinor,
              expectedPriceSelection: l.snapshot.priceSelection!,
              action: action,
              unitPriceMinor: value,
            ),
          );
          await service.cambiarPrecioLinea(intent);
        }

        final normal = await add(pv.id);
        await toggle('offer');
        await price(normal, 'set_normal');
        await a.quantityCommands.actualizarProducto(
          ActualizarProductoBorradorCommand(saleItemId: normal, quantity: 2),
        );
        final manual = await add(pv.id);
        await price(manual, 'set_manual', value: 920);
        await a.quantityCommands.actualizarProducto(
          ActualizarProductoBorradorCommand(saleItemId: manual, quantity: 3),
        );
        final offer = await add(pv.id);
        await toggle('normal');
        await price(offer, 'set_offer');
        await a.quantityCommands.actualizarProducto(
          ActualizarProductoBorradorCommand(saleItemId: offer, quantity: 2),
        );
        final inherited = await add(pv.id);
        final grams = await add(mv.id, quantity: '0.7');
        await price(grams, 'set_manual', value: 9000);
        final rounded = await add(mv.id, quantity: '0.333');
        await price(rounded, 'set_manual', value: 9555);
        await toggle('offer');
        await toggle('normal');
        final draft = (await a.db.saleDao.findDraft(
          a.context.userId,
          a.context.deviceId,
        ))!;
        final captured = await a.db.saleDao.items(draft.id);
        expect(captured.map((l) => l.snapshot.priceSelection), [
          'normal',
          'manual',
          'offer',
          'inherit',
          'manual',
          'manual',
        ]);
        expect(captured.map((l) => l.snapshot.totalMinor), [
          2000,
          2760,
          1000,
          1000,
          6300,
          3182,
        ]);
        expect(
          captured
              .singleWhere((l) => l.id == inherited)
              .snapshot
              .priceSnapshotVersion,
          2,
        );
        expect(draft.totalMinor, 16242);
        // A later configuration with the same consumption makes price/consumption
        // event identities independent without rewriting the captured snapshot.
        await update(a, piece, later: false);
        await update(a, measured, later: false);
        await sync(a);
        await b.pull(url).pullAvailableEvents();
        final confirmationId = await a.payments.confirmar(
          ConfirmarVentaCommand(
            saleId: draft.id,
            expectedVersion: draft.version,
            expectedDraftEventId: draft.lastEventId!,
            expectedTotalMinor: 16242,
            paymentMethod: method,
            clienteId: customer,
            receivedMinor: method == 'cash' ? 17000 : null,
          ),
        );
        final confirmation = (await a.history.eventById(confirmationId))!;
        final payload = VentaConfirmadaPayload.fromJson(confirmation.payload);
        expect(payload.pricingContractVersion, 3);
        expect(
          payload.lines.map((l) => l.snapshot.toJson()),
          captured.map((l) => l.snapshot.toJson()),
        );
        expect(
          payload.lines.every(
            (l) =>
                l.configurationEventId != l.snapshot.priceConfigurationEventId,
          ),
          isTrue,
        );
        final adjustments = (await a.storedEvents())
            .where((e) => e.eventType == 'precio_linea_venta_borrador_cambiado')
            .toList();
        expect(adjustments, hasLength(5));
        expect(
          adjustments.every((e) => e.deliveryStatus == 'not_required'),
          isTrue,
        );
        for (final e in adjustments) {
          expect(payload.dependencyEventIds, isNot(contains(e.eventId)));
        }
        // Confirmation stays offline while B changes catalog on the real server.
        await update(b, piece, later: true);
        await update(b, measured, later: true);
        await sync(b);
        await http.post(Uri.parse('$bridge/capability/off'));
        await expectLater(
          a.gate(enabled: false).requireCompatible(),
          throwsStateError,
        );
        final lossy = _LosePushResponse();
        addTearDown(lossy.close);
        await expectLater(
          a.push(url, client: lossy).pushPendingEvents(),
          throwsA(isA<SyncPushException>()),
        );
        expect(lossy.lost, isTrue);
        expect(lossy.sentTypes, ['venta_confirmada']);
        final committed = await serverRows();
        expect(
          (await a.history.eventById(confirmationId))!.deliveryStatus,
          'pending',
        );
        await a.dispose();
        a = LinePricingS5Terminal(directory, device, url);
        a.config.update(a.config.config.copyWith(cashEnabled: true));
        await a.gate().requireCompatible();
        await sync(a);
        expect((await duplicate(confirmation))['status'], 'duplicate');
        await Future.wait([
          duplicate(confirmation),
          duplicate(confirmation),
        ]).then(
          (r) => expect(r.every((v) => v['status'] == 'duplicate'), isTrue),
        );
        final afterRetry = await serverRows();
        for (final table in [
          'sales',
          'sale_items',
          'sale_payments',
          'credit_sales',
          'cash_movements',
          'inventory_movements',
          'inventory_balances',
          'loyalty_movements',
        ]) {
          expect(afterRetry[table], committed[table], reason: table);
        }
        final remoteEvents = afterRetry['events'] as List;
        for (final e in adjustments) {
          expect(remoteEvents.any((r) => r['event_id'] == e.eventId), isFalse);
        }
        await b.pull(url).pullAvailableEvents(limit: 2);
        final remote = (await ConfirmedSaleRepositoryImpl(
          DriftConfirmedSaleStore(b.db),
        ).watchSales().first).singleWhere((s) => s.id == draft.id);
        expect(remote.totalMinor, 16242);
        expect(remote.items.map((l) => l.unitPriceMinor), [
          1000,
          920,
          500,
          1000,
          9000,
          9555,
        ]);
        final remoteEvent = (await b.history.eventById(confirmationId))!;
        expect(remoteEvent.payload, confirmation.payload);
        expect(
          SalesReportsCalculator.ventasTotales(
            ReportPeriod.day(remote.createdAt),
            [remote],
          ),
          BigInt.from(16242),
        );
        expect(
          SalesReportsCalculator.lineCost(remote.items.last, 6000),
          BigInt.from(1998),
        );
        expect(
          SalesReportsCalculator.grossProfit(
            ReportPeriod.day(remote.createdAt),
            [remote],
          ).profitMinor,
          BigInt.from(5244),
        );
        final display = SaleReceiptDisplay(remote);
        expect(display.semanticLabel, contains('90.00'));
        expect(display.semanticLabel, contains('63.00'));
        final returns = <Map<String, Object?>>[];
        Future<void> giveBack(
          Map<String, ({int quantity, String destination})> selections,
          int revision,
        ) async {
          final p = await PrepareSaleAdjustment(a.adjustments, a.cashStore)(
            saleId: draft.id,
            expectedRevision: revision,
            voidSale: false,
            reason: 'S5 devolución',
            action: 'refund_completed',
            reference: method == 'transfer' ? 'S5 devolución acreditada' : null,
            selections: selections,
          );
          final command = RegistrarDevolucionVentaCommand(
            payload: DevolucionVentaRegistradaPayload.fromJson(p.toJson()),
            userId: a.context.userId,
            deviceId: a.context.deviceId,
          );
          await a.adjustments.devolver(command);
          await a.adjustments.devolver(command);
          await sync(a);
          expect(
            (await duplicate(
              (await a.history.eventById(p.eventId))!,
            ))['status'],
            'duplicate',
          );
          returns.add(p.toJson());
        }

        await giveBack({
          rounded: (quantity: 1, destination: 'restock'),
          manual: (quantity: 1, destination: 'restock'),
        }, 0);
        await giveBack({
          rounded: (quantity: 1, destination: 'restock'),
          manual: (quantity: 1, destination: 'restock'),
        }, 1);
        final remaining = <String, ({int quantity, String destination})>{};
        for (final l in captured) {
          final count =
              l.snapshot.quantity ?? l.snapshot.measuredQuantityAtomic!;
          final used = l.id == rounded || l.id == manual ? 2 : 0;
          if (count > used) {
            remaining[l.id] = (quantity: count - used, destination: 'restock');
          }
        }
        await giveBack(remaining, 2);
        expect(
          returns.fold<int>(0, (n, p) => n + (p['total_minor'] as int)),
          16242,
        );
        await expectLater(
          PrepareSaleAdjustment(a.adjustments, a.cashStore)(
            saleId: draft.id,
            expectedRevision: 3,
            voidSale: false,
            reason: 'Exceso',
            action: 'refund_completed',
            reference: method == 'transfer' ? 'S5 devolución acreditada' : null,
            selections: {normal: (quantity: 1, destination: 'restock')},
          ),
          throwsA(anything),
        );
        await b.pull(url).pullAvailableEvents(limit: 2);
        final finalRows = await serverRows();
        final serverSale = (finalRows['sales'] as List).singleWhere(
          (r) => r['sale_id'] == draft.id,
        );
        expect(serverSale['total_minor'], '16242');
        for (final resource in [pv.inventoryItemId, mv.inventoryItemId]) {
          final balance = (finalRows['inventory_balances'] as List).singleWhere(
            (r) => r['inventory_item_id'] == resource,
          );
          expect(
            balance['quantity_on_hand_atomic'],
            resource == pv.inventoryItemId ? '100' : '10000',
          );
        }
        if (method == 'credit') {
          final reductions = (finalRows['sale_credit_reductions'] as List)
              .where((r) => r['credit_id'] == draft.id);
          expect(
            reductions.fold<int>(
              0,
              (n, r) => n + int.parse(r['amount_minor'] as String),
            ),
            16242,
          );
        }
        final points = (finalRows['loyalty_movements'] as List).where(
          (r) => r['sale_id'] == draft.id,
        );
        expect(points.where((r) => r['kind'] == 'earn'), hasLength(1));
        expect(
          points.fold<BigInt>(
            BigInt.zero,
            (n, r) => n + BigInt.parse(r['points_atoms'] as String),
          ),
          BigInt.zero,
        );
        final returned = (await ConfirmedSaleRepositoryImpl(
          DriftConfirmedSaleStore(b.db),
          adjustments: SaleAdjustmentRepositoryImpl(b.db),
        ).watchSales().first).singleWhere((s) => s.id == draft.id);
        expect(
          SalesReportsCalculator.ventasTotales(
            ReportPeriod.day(returned.createdAt),
            [returned],
          ),
          BigInt.zero,
        );
        expect(
          SalesReportsCalculator.grossProfit(
            ReportPeriod.day(returned.createdAt),
            [returned],
          ).profitMinor,
          BigInt.zero,
        );
        if (method == 'credit') {
          expect(
            (await CustomerAccountRepositoryImpl(
              b.db,
            ).watchAccount(customer).first).balanceMinor,
            BigInt.zero,
          );
        }
        if (method == 'cash') {
          final movements = (finalRows['cash_movements'] as List).where(
            (r) => r['session_id'] == payload.cash!.sessionId,
          );
          expect(
            movements.fold<int>(
              0,
              (n, r) =>
                  n +
                  (r['direction'] == 'in' ? 1 : -1) *
                      int.parse(r['amount_minor'] as String),
            ),
            0,
          );
        }
        await http.post(Uri.parse('$bridge/capability/on'));
        // Fresh manual sale can be voided; prior returns cannot be voided again.
        await add(pv.id);
        final vd = (await a.db.saleDao.findDraft(
          a.context.userId,
          a.context.deviceId,
        ))!;
        final vi = (await a.db.saleDao.items(vd.id)).single.id;
        await price(vi, 'set_manual', value: 777);
        final ready = (await a.db.saleDao.findById(vd.id))!;
        await a.payments.confirmar(
          ConfirmarVentaCommand(
            saleId: ready.id,
            expectedDraftEventId: ready.lastEventId!,
            expectedTotalMinor: 777,
            paymentMethod: method,
            clienteId: customer,
          ),
        );
        await sync(a);
        final voidPayload =
            await PrepareSaleAdjustment(a.adjustments, a.cashStore)(
              saleId: ready.id,
              expectedRevision: 0,
              voidSale: true,
              reason: 'S5 anulación',
              action: 'refund_completed',
              reference: method == 'transfer'
                  ? 'S5 devolución acreditada'
                  : null,
            );
        final voidCommand = AnularVentaCommand(
          payload: VentaAnuladaPayload.fromJson(voidPayload.toJson()),
          userId: a.context.userId,
          deviceId: a.context.deviceId,
        );
        await a.adjustments.anular(voidCommand);
        await a.adjustments.anular(voidCommand);
        await sync(a);
        expect(voidPayload.totalMinor, 777);
        final evidence = {
          'method': method,
          'logical_terminals': [device, b.context.deviceId],
          'directory': directory.path,
          'sale_id': draft.id,
          'confirmation': confirmation.toPushJson(),
          'returns': returns,
          'void': voidPayload.toJson(),
          'server': await serverRows(),
        };
        File(
          '${File(input).parent.parent.path}/http-$method.json',
        ).writeAsStringSync(
          const JsonEncoder.withIndent('  ').convert(evidence),
        );
      },
      skip: skip,
      timeout: const Timeout(Duration(minutes: 3)),
    );
  }
}
