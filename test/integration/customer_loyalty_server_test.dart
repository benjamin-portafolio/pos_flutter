import 'package:pos_flutter/application/commands/customer_cards/redeem_loyalty_points_command.dart';
import 'package:pos_flutter/application/commands/ventas/prepare_sale_adjustment.dart';
import 'package:pos_flutter/application/commands/ventas/registrar_devolucion_venta_command.dart';
import 'package:pos_flutter/application/sync/payloads/devolucion_venta_registrada_payload.dart';
import 'package:pos_flutter/data/local/drift/drift_cash_projection_store.dart';
import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/drift/drift_customer_loyalty_store.dart';
import 'package:pos_flutter/data/local/recovery/drift_recovery_snapshot_source.dart';
import 'package:pos_flutter/data/local/recovery/sqlite_baseline_bootstrap_installer.dart';
import 'package:pos_flutter/application/recovery/recovery_cancellation.dart';
import 'package:pos_flutter/application/recovery/recovery_customer_loyalty_validator.dart';
import 'package:pos_flutter/application/recovery/recovery_json.dart';
import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/commands/local_command_context.dart';
import 'package:pos_flutter/application/commands/clientes/cliente_command_service.dart';
import 'package:pos_flutter/application/commands/clientes/crear_cliente_command.dart';
import 'package:pos_flutter/application/commands/customer_cards/customer_loyalty_command_service.dart';
import 'package:pos_flutter/application/commands/customer_cards/assign_customer_card_command.dart';
import 'package:pos_flutter/application/commands/customer_cards/select_sale_customer_command.dart';
import 'package:pos_flutter/application/commands/customer_cards/save_loyalty_program_command.dart';
import 'package:pos_flutter/application/commands/ventas/agregar_producto_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/confirmar_venta_command.dart';
import 'package:pos_flutter/application/commands/ventas/venta_command_service.dart';
import 'package:pos_flutter/application/commands/creditos/credito_command_service.dart';
import 'package:pos_flutter/application/commands/creditos/registrar_abono_command.dart';
import 'package:pos_flutter/application/sync/supplier_replenishment_availability.dart';
import 'package:pos_flutter/application/sync/sync_endpoint_config.dart';
import 'package:pos_flutter/domain/customer_cards/loyalty_program.dart';
import 'package:pos_flutter/data/local/drift/drift_customer_credit_store.dart';
import '../support/variant_tracking_harness.dart';
import '../application/customer_cards/customer_cards_test.dart' as cards;

void main() {
  final url = Platform.environment['POS_CUSTOMER_CARDS_SYNC_URL'];
  test(
    'HTTP real: two offline assignments preserve both sales and block only losing points',
    () async {
      final a = VariantTrackingHarness(
        mode: AppMode.serverSync,
        isolatedSyncHarness: true,
        context: LocalCommandContext(
          deviceId: const Uuid().v4(),
          userId: 'loyalty-test',
        ),
      );
      final b = VariantTrackingHarness(
        mode: AppMode.serverSync,
        isolatedSyncHarness: true,
        context: LocalCommandContext(
          deviceId: const Uuid().v4(),
          userId: 'loyalty-test',
        ),
      );
      for (final h in [a, b]) {
        addTearDown(h.db.close);
        addTearDown(h.config.dispose);
      }
      Future<void> sync(VariantTrackingHarness h) async {
        for (var i = 0; i < 20; i++) {
          final pre = await h.preflight(url!).preflightPendingEvents();
          if (pre.requiresFullPullBeforePush) {
            await h.pull(url).pullAvailableEvents();
            await h.preflight(url).revalidatePendingEvents();
            continue;
          }
          await h.push(url).pushPendingEvents();
          await h.pull(url).pullAvailableEvents();
          if ((await h.history.pendingEvents()).isEmpty) return;
        }
        fail('No converge: ${await h.history.pendingEvents()}');
      }

      ClienteCommandService clients(VariantTrackingHarness h) =>
          ClienteCommandService(
            eventStore: h.events,
            clienteProjectionStore: h.clientes,
            commandContext: h.context,
          );
      CustomerLoyaltyCommandService loyalty(VariantTrackingHarness h) =>
          CustomerLoyaltyCommandService(
            store: h.loyalty,
            cards: h.cards,
            clientes: h.clientes,
            drafts: h.db.saleDao,
            events: h.events,
            context: h.context,
            customerCommands: clients(h),
            availability: SupplierReplenishmentAvailability(
              config: h.config,
              endpoint: SyncEndpointConfig(initialBaseUrl: url!),
              store: cards.Capabilities()
                ..value = [
                  'customer_cards_v1',
                  'customer_card_short_codes_v1',
                  'customer_loyalty_v1',
                  'loyalty_redemptions_v1',
                ],
            ),
          );
      final cardService = cards.service(
        a,
        caps: cards.Capabilities()
          ..value = [
            'customer_cards_v1',
            'customer_card_short_codes_v1',
            'customer_loyalty_v1',
          ],
      );
      await cardService.saveProgram(
        SaveLoyaltyProgramCommand(
          program: LoyaltyProgram(
            name: 'Puntos',
            rateMicros: 1000000,
            targetPoints: 20,
            benefit: 'Capturado',
          ),
          base: null,
        ),
      );
      final batch = await cardService.issue(cards.issue(count: 1));
      final product = await a.create(tracked: false, standardCost: '6');
      await sync(a);
      await b.pull(url!).pullAvailableEvents();
      final ana = await clients(
        a,
      ).crearCliente(const CrearClienteCommand(nombre: 'Ana'));
      final beto = await clients(
        b,
      ).crearCliente(const CrearClienteCommand(nombre: 'Beto'));
      Future<String> buy(
        VariantTrackingHarness h,
        String customer, {
        bool credit = false,
      }) async {
        final card = (await h.loyalty.card(batch.cards.single.code))!;
        await loyalty(h).select(
          SelectSaleCustomerCommand(
            saleId: const Uuid().v4(),
            expectedEventId: null,
            clienteId: customer,
            cardId: card.cardId,
            assignmentEventId: card.assignmentEventId,
          ),
        );
        await h.drafts.agregar(
          AgregarProductoBorradorCommand(variantId: product.variantId),
        );
        final draft = (await h.db.saleDao.findDraft(
          h.context.userId,
          h.context.deviceId,
        ))!;
        await VentaCommandService(
          drafts: h.db.saleDao,
          products: h.products,
          inventory: h.inventory,
          events: h.events,
          context: h.context,
          clientes: h.clientes,
          loyalty: loyalty(h),
        ).confirmar(
          ConfirmarVentaCommand(
            saleId: draft.id,
            expectedDraftEventId: draft.lastEventId!,
            expectedTotalMinor: draft.totalMinor,
            clienteId: customer,
            paymentMethod: credit ? 'credit' : 'cash',
          ),
        );
        return draft.id;
      }

      await loyalty(a).assign(
        AssignCustomerCardCommand(
          code: batch.cards.single.code,
          clienteId: ana,
        ),
      );
      await loyalty(b).assign(
        AssignCustomerCardCommand(
          code: batch.cards.single.code,
          clienteId: beto,
        ),
      );
      final saleA = await buy(a, ana), saleB = await buy(b, beto);
      expect((await b.loyalty.watchBalance(beto).first).availableText, '4');
      await sync(a);
      await sync(b);
      await a.pull(url).pullAvailableEvents();
      for (final h in [a, b]) {
        expect((await h.loyalty.card(batch.cards.single.code))!.clienteId, ana);
        final sales = await h.db.select(h.db.sales).get();
        expect(sales.where((s) => s.id == saleA).single.clienteId, ana);
        expect(sales.where((s) => s.id == saleB).single.clienteId, beto);
        expect((await h.loyalty.watchBalance(ana).first).availableText, '4');
        final losing = await h.loyalty.watchBalance(beto).first;
        expect(losing.available, BigInt.zero);
        expect(losing.blockedText, '4');
        expect(
          (await h.db.select(h.db.customerCardAssignments).get()).length,
          1,
        );
      }
      final sale = await buy(a, ana, credit: true);
      await sync(a);
      await b.pull(url).pullAvailableEvents();
      expect((await b.loyalty.watchBalance(ana).first).pendingText, '4');
      await CreditoCommandService(
        store: DriftCustomerCreditStore(b.db),
        clientes: b.clientes,
        events: b.events,
        context: b.context,
      ).registrarAbono(
        RegistrarAbonoCommand(
          id: const Uuid().v4(),
          clienteId: ana,
          amountMinor: 1000,
          method: 'transfer',
        ),
      );
      await sync(b);
      await a.pull(url).pullAvailableEvents();
      expect((await a.loyalty.watchBalance(ana).first).availableText, '8');
      expect((await a.loyalty.watchBalance(ana).first).pending, BigInt.zero);
      await a.pull(url).pullAvailableEvents();
      expect(
        (await a.db.select(a.db.loyaltyMovements).get())
            .where((m) => m.saleId == sale)
            .length,
        1,
      );
      final adjustment =
          await PrepareSaleAdjustment(
            a.adjustments,
            DriftCashProjectionStore(a.db),
          ).call(
            saleId: sale,
            expectedRevision: 0,
            voidSale: false,
            reason: 'Devolución de prueba',
            action: 'credit_reduction',
            selections: {
              (await a.db.saleDao.items(sale)).single.id: (
                quantity: 1,
                destination: 'untracked',
              ),
            },
          );
      await a.adjustments.devolver(
        RegistrarDevolucionVentaCommand(
          payload: DevolucionVentaRegistradaPayload.fromJson(
            adjustment.toJson(),
          ),
          userId: a.context.userId,
          deviceId: a.context.deviceId,
        ),
      );
      await sync(a);
      await b.pull(url).pullAvailableEvents();
      for (final h in [a, b]) {
        expect((await h.loyalty.watchBalance(ana).first).availableText, '4');
        expect((await h.loyalty.watchBalance(beto).first).blockedText, '4');
        expect(
          (await h.db.select(h.db.loyaltyMovements).get())
              .where((m) => m.saleId == sale && m.kind == 'reverse')
              .length,
          1,
        );
      }
      // Both tablets spend the same offline balance. The server accepts one
      // debit and preserves the other as an incident without double spending.
      await cardService.saveProgram(
        SaveLoyaltyProgramCommand(
          program: LoyaltyProgram(
            name: 'Puntos',
            rateMicros: 1000000,
            targetPoints: 3,
            benefit: 'Café de regalo',
          ),
          base: await a.cards.program(),
        ),
      );
      await sync(a);
      await b.pull(url).pullAvailableEvents();
      final programEvent = (await a.cards.program())!.lastEventId!;
      final canjeA = RedeemLoyaltyPointsCommand(
        id: const Uuid().v4(),
        clienteId: ana,
        expectedProgramEventId: programEvent,
      );
      final canjeB = RedeemLoyaltyPointsCommand(
        id: const Uuid().v4(),
        clienteId: ana,
        expectedProgramEventId: programEvent,
      );
      await loyalty(a).redeem(canjeA);
      await loyalty(b).redeem(canjeB);
      expect((await a.loyalty.watchBalance(ana).first).availableText, '1');
      expect((await b.loyalty.watchBalance(ana).first).availableText, '1');
      await sync(a);
      await sync(b);
      await a.pull(url).pullAvailableEvents();
      for (final h in [a, b]) {
        expect((await h.loyalty.watchBalance(ana).first).availableText, '1');
        await h.pull(url).pullAvailableEvents();
        await h.loyalty.rebuild();
        expect((await h.loyalty.watchBalance(ana).first).availableText, '1');
      }
      expect(
        (await b.loyalty.redemptionEvent(canjeB.id))!.deliveryStatus,
        'conflict',
      );
      expect(
        (await b.loyalty.watchMovements(ana).first).singleWhere(
          (m) => m['id'] == canjeB.id,
        )['state'],
        'redemption_conflict',
      );
      await loyalty(a).redeem(canjeA);
      expect(
        (await a.loyalty.watchMovements(ana).first).where(
          (m) => m['kind'] == 'redeem' && m['state'] == 'available',
        ),
        hasLength(1),
      );
      // Bootstrap into a third SQLite validates the real wire mapping of both
      // new tables, exact point atoms, blocked ownership and paid credit.
      final directory = await Directory.systemTemp.createTemp(
        'loyalty-bootstrap-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final snapshot = await DriftRecoverySnapshotSource(a.db).capture(
        privateDirectory: directory,
        mode: AppMode.serverSync,
        deviceId: a.context.deviceId,
        appRevision: 'loyalty-e2',
        cancellation: RecoveryCancellation(),
      );
      addTearDown(snapshot.close);
      RecoveryCustomerLoyaltyValidator.validate(snapshot);
      final chunks = <List<int>>[],
          descriptors = <Map<String, Object?>>[],
          summary = <String, Object?>{},
          digests = <String, String>{};
      for (final entity in snapshot.exportEntities) {
        final rows = snapshot.exportRows(entity).toList();
        final bytes = utf8.encode(
          rows
              .map(
                (r) => '${recoveryCanonical({'entity': entity, 'row': r})}\n',
              )
              .join(),
        );
        summary[entity] = '${rows.length}';
        digests[entity] = sha256
            .convert(
              utf8.encode(rows.map((r) => '${recoveryCanonical(r)}\n').join()),
            )
            .toString();
        if (rows.isNotEmpty) {
          descriptors.add({
            'index': chunks.length,
            'entity': entity,
            'rows': rows.length,
            'bytes': bytes.length,
            'sha256': sha256.convert(bytes).toString(),
          });
          chunks.add(bytes);
        }
      }
      summary['row_digests'] = digests;
      final maxSequence = (await a.db.select(a.db.events).get())
          .map((e) => e.serverSequence ?? 0)
          .reduce((a, b) => a > b ? a : b);
      final descriptor = <String, Object?>{
        'format': 'pos-baseline-bootstrap/1',
        'bootstrap_version': 1,
        'dataset_id': const Uuid().v4(),
        'server_instance_id': const Uuid().v4(),
        'generation_id': const Uuid().v4(),
        'baseline_high_watermark': '$maxSequence',
        'summary': summary,
        'chunks': descriptors,
      };
      final installed = await SqliteBaselineBootstrapInstaller(
        Directory('${directory.path}/third-tablet'),
      ).install(descriptor, (i) async => chunks[i]);
      final third = AppDatabase.forTesting(NativeDatabase(File(installed)));
      addTearDown(third.close);
      final recovered = DriftCustomerLoyaltyStore(third);
      expect((await recovered.card(batch.cards.single.code))!.clienteId, ana);
      expect((await recovered.watchBalance(ana).first).availableText, '1');
      expect(
        (await recovered.watchMovements(ana).first).where(
          (m) => m['kind'] == 'redeem',
        ),
        hasLength(1),
      );
      expect((await recovered.watchBalance(beto).first).blockedText, '4');
      if (Platform.environment['POS_LOYALTY_EVIDENCE'] case final String path) {
        await File(path).writeAsString(
          jsonEncode({
            'winner_customer': ana,
            'loser_customer': beto,
            'sales_preserved': [saleA, saleB, sale],
            'winner_points_after_payment': '8',
            'winner_points_after_return': '4',
            'winner_points_after_redemption': '1',
            'redemption_winner': canjeA.id,
            'redemption_conflict': canjeB.id,
            'loser_blocked': '4',
          }),
        );
      }
    },
    skip: url == null ? 'Requires isolated loopback HTTP/PostgreSQL' : false,
  );
}
