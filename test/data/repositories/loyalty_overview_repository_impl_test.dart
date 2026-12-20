import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drift/native.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/commands/clientes/crear_cliente_command.dart';
import 'package:pos_flutter/application/commands/articulos/crear_articulo_command.dart';
import 'package:pos_flutter/application/commands/articulos/crear_articulo_variante_command.dart';
import 'package:pos_flutter/application/commands/creditos/credito_command_service.dart';
import 'package:pos_flutter/application/commands/creditos/registrar_abono_command.dart';
import 'package:pos_flutter/application/commands/customer_cards/assign_customer_card_command.dart';
import 'package:pos_flutter/application/commands/customer_cards/save_loyalty_program_command.dart';
import 'package:pos_flutter/application/commands/ventas/agregar_producto_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/anular_venta_command.dart';
import 'package:pos_flutter/application/commands/ventas/confirmar_venta_command.dart';
import 'package:pos_flutter/application/commands/ventas/prepare_sale_adjustment.dart';
import 'package:pos_flutter/application/commands/ventas/registrar_devolucion_venta_command.dart';
import 'package:pos_flutter/application/commands/ventas/venta_command_service.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/sync/payloads/devolucion_venta_registrada_payload.dart';
import 'package:pos_flutter/application/sync/payloads/loyalty_points_redeemed_payload.dart';
import 'package:pos_flutter/application/sync/payloads/venta_anulada_payload.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/drift/drift_cash_projection_store.dart';
import 'package:pos_flutter/data/local/drift/drift_customer_credit_store.dart';
import 'package:pos_flutter/data/repositories/loyalty_overview_repository_impl.dart';
import 'package:pos_flutter/domain/customer_cards/loyalty_calculator.dart';
import 'package:pos_flutter/domain/articulos/sale_configuration.dart';
import 'package:pos_flutter/domain/inventario/inventory_unit_ids.dart';
import 'package:pos_flutter/domain/customer_cards/loyalty_program.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_overview.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_overview_query.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_period.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_rank_order.dart';
import 'package:uuid/uuid.dart';

import '../../application/customer_cards/customer_cards_test.dart' as cards;
import '../../support/loyalty_redemption_harness.dart';

final _all = LoyaltyPeriod.custom(
  firstDay: DateTime(2000),
  lastDay: DateTime(2100),
);
BigInt _points(int value) =>
    BigInt.from(value) * LoyaltyCalculator.atomsPerPoint;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final mode in AppMode.values) {
    group(mode.storageValue, () {
      late LoyaltyRedemptionHarness h;
      late LoyaltyOverviewRepositoryImpl repo;
      setUp(() {
        h = LoyaltyRedemptionHarness(mode: mode);
        repo = LoyaltyOverviewRepositoryImpl(h.db, mode: mode);
      });
      tearDown(() async {
        await h.db.close();
        await h.config.dispose();
      });
      Future<LoyaltyOverview> read({
        String search = '',
        int page = 0,
        int pageSize = 10,
        LoyaltyRankOrder order = LoyaltyRankOrder.purchases,
        LoyaltyPeriod? period,
      }) => repo
          .watchOverview(
            LoyaltyOverviewQuery(
              period: period ?? _all,
              search: search,
              page: page,
              pageSize: pageSize,
              order: order,
            ),
          )
          .first;

      test(
        'sin compras/programa: promedio/meta ausentes, conocidos incluyen incidencias',
        () async {
          final id = await h.clients.crearCliente(
            const CrearClienteCommand(nombre: 'Con incidencia'),
          );
          await (h.db.update(h.db.clientes)..where((t) => t.id.equals(id)))
              .write(const ClientesCompanion(active: Value(false)));
          final r = await read();
          expect(r.program, isNull);
          expect(r.metrics.registeredCustomers, 1);
          expect(r.metrics.readyCustomers, isNull);
          expect(r.metrics.average, isNull);
          expect(r.ranking.rows, isEmpty);
          expect(r.metrics.currentBalance.available, BigInt.zero);
        },
      );

      test(
        '10 + 20 + 0: media bruta 10; varias tarjetas/líneas no multiplican',
        () async {
          await h.prepare();
          final ten = (await h.create(
            tracked: false,
            standardCost: '0',
          )).variantId;
          final zero = (await h.create(
            tracked: false,
            standardCost: '10',
          )).variantId;
          await _sale(h, [ten]);
          await _sale(h, [ten, ten]);
          await _sale(h, [zero]);
          final batch = await cards
              .service(h, caps: h.capabilities)
              .issue(cards.issue(count: 2));
          for (final c in batch.cards) {
            await h.loyaltyCommands.assign(
              AssignCustomerCardCommand(code: c.code, clienteId: h.customerId),
            );
          }
          final r = await read();
          expect(r.metrics.registeredCustomers, 1);
          expect(r.metrics.earningCustomers, 1);
          expect(r.metrics.generatedAtoms, _points(30));
          expect(r.metrics.average!.numeratorAtoms, _points(30));
          expect(r.metrics.average!.denominatorPurchases, BigInt.from(3));
          expect(r.ranking.rows.single.purchases, 3);
          expect(r.ranking.rows.single.netMinor, BigInt.from(4000));
          await _sameBalance(h, r);
        },
      );

      test(
        'crédito pendiente, abonos y liquidación reactiva conservan fecha de compra',
        () async {
          await h.prepare();
          await h.earn(credit: true);
          final stream = StreamIterator(
            repo.watchOverview(LoyaltyOverviewQuery(period: _all)),
          );
          addTearDown(stream.cancel);
          expect(await stream.moveNext(), isTrue);
          expect(stream.current.metrics.evaluatedPurchases, 0);
          expect(stream.current.metrics.currentBalance.pending, _points(4));
          final initialDate = stream.current.ranking.rows.single.lastPurchaseAt;
          final payments = CreditoCommandService(
            store: DriftCustomerCreditStore(h.db),
            clientes: h.clientes,
            events: h.events,
            context: h.context,
          );
          await payments.registrarAbono(
            RegistrarAbonoCommand(
              id: const Uuid().v4(),
              clienteId: h.customerId,
              amountMinor: 999,
              method: 'transfer',
            ),
          );
          var r = await read();
          expect(r.metrics.evaluatedPurchases, 0);
          expect(r.ranking.rows.single.purchases, 1);
          await payments.registrarAbono(
            RegistrarAbonoCommand(
              id: const Uuid().v4(),
              clienteId: h.customerId,
              amountMinor: 1,
              method: 'transfer',
            ),
          );
          r = await _until(stream, (r) => r.metrics.evaluatedPurchases == 1);
          expect(r.metrics.generatedAtoms, _points(4));
          expect(r.metrics.currentBalance.pending, BigInt.zero);
          expect(r.ranking.rows.single.lastPurchaseAt, initialDate);
          await _sameBalance(h, r);
        },
      );

      test(
        'tasa/meta vigentes no recalculan historia; retirar programa conserva saldos',
        () async {
          await h.prepare();
          await h.earn();
          final service = cards.service(h, caps: h.capabilities);
          await service.saveProgram(
            SaveLoyaltyProgramCommand(
              program: LoyaltyProgram(
                name: 'Nuevo',
                rateMicros: 2000000,
                targetPoints: 9,
                benefit: 'Otro',
              ),
              base: await h.cards.program(),
            ),
          );
          var r = await read();
          expect(r.metrics.generatedAtoms, _points(4));
          expect(r.metrics.readyCustomers, 0);
          expect(r.program!.rateMicros, 2000000);
          await h.program(2);
          expect((await read()).metrics.readyCustomers, 1);
          await service.saveProgram(
            SaveLoyaltyProgramCommand(
              program: null,
              base: await h.cards.program(),
            ),
          );
          r = await read();
          expect(r.program, isNull);
          expect(r.metrics.readyCustomers, isNull);
          expect(r.metrics.generatedAtoms, _points(4));
          await _sameBalance(h, r);
        },
      );

      test(
        'canjes históricos locales/aplicados, rechazados, conflicto y failed',
        () async {
          await h.prepare();
          await h.earn();
          await h.earn();
          final a = await h.intent();
          await h.loyaltyCommands.redeem(a);
          await h.program(2);
          final b = await h.intent();
          await h.loyaltyCommands.redeem(b);
          var r = await read();
          expect(r.metrics.generatedAtoms, _points(8));
          expect(r.metrics.redemptions, 2);
          expect(r.metrics.redeemedAtoms, _points(5));
          expect(r.metrics.currentBalance.available, _points(3));
          await _sameBalance(h, r);
          for (final status in ['rejected', 'conflict']) {
            await h.history.updateEventSyncStatus(
              a.id,
              status,
              rejectionReason: 'Ensayo',
            );
            r = await read();
            expect(r.metrics.redemptions, 1);
            expect(r.metrics.redeemedAtoms, _points(2));
            expect(r.metrics.currentBalance.available, _points(6));
            await _sameBalance(h, r);
          }
          await (h.db.update(h.db.events)..where((t) => t.eventId.equals(b.id)))
              .write(const EventsCompanion(applicationStatus: Value('failed')));
          r = await read();
          expect(r.metrics.redemptions, 0);
          expect(r.metrics.currentBalance.available, _points(8));
          await _sameBalance(h, r);
        },
      );

      test(
        'parcial/total/anulación, múltiples ajustes y negativos después del canje',
        () async {
          await h.prepare();
          final sale = await _sale(h, [h.variantId, h.variantId]);
          await h.loyaltyCommands.redeem(await h.intent());
          await _adjust(h, sale.aggregateId, quantity: 1);
          var r = await read();
          expect(r.ranking.rows.single.purchases, 1);
          expect(r.ranking.rows.single.netMinor, BigInt.from(1000));
          expect(r.metrics.generatedAtoms, _points(8));
          expect(r.metrics.currentBalance.available, _points(1));
          await _sameBalance(h, r);
          await _adjust(h, sale.aggregateId, quantity: 1, revision: 1);
          r = await read();
          expect(r.ranking.rows, isEmpty);
          expect(r.metrics.generatedAtoms, _points(8));
          expect(r.metrics.evaluatedPurchases, 1);
          expect(r.metrics.currentBalance.available, _points(-3));
          await _sameBalance(h, r);
          final other = await _sale(h, [h.variantId]);
          await _adjust(h, other.aggregateId, voidSale: true);
          r = await read();
          expect(r.ranking.rows, isEmpty);
          expect(r.metrics.generatedAtoms, _points(12));
          expect(r.metrics.evaluatedPurchases, 2);
        },
      );

      test(
        'ramas perdedoras y ajustes rechazados no reducen neto; gratis conserva compra',
        () async {
          await h.prepare();
          final original = await _sale(h, [h.variantId, h.variantId]);
          await _adjust(h, original.aggregateId, quantity: 1);
          final adjustment =
              (await h.db.select(h.db.saleAdjustments).get()).single;
          await (h.db.update(
            h.db.saleAdjustments,
          )..where((t) => t.id.equals(adjustment.id))).write(
            const SaleAdjustmentsCompanion(commercialActive: Value(false)),
          );
          expect(
            (await read()).ranking.rows.single.netMinor,
            BigInt.from(2000),
          );
          await (h.db.update(
            h.db.saleAdjustments,
          )..where((t) => t.id.equals(adjustment.id))).write(
            const SaleAdjustmentsCompanion(commercialActive: Value(true)),
          );
          await (h.db.update(h.db.events)
                ..where((t) => t.eventId.equals(adjustment.eventId)))
              .write(const EventsCompanion(deliveryStatus: Value('rejected')));
          expect(
            (await read()).ranking.rows.single.netMinor,
            BigInt.from(2000),
          );
          // El redondeo de una cantidad medida pequeña produce importe cero
          // con mercancía positiva, usando el contrato/comando real.
          await h.commands.crearArticulo(
            CrearArticuloCommand.conVariantes(
              nombre: 'Medido mínimo',
              saleConfiguration: MeasuredSaleConfiguration(
                saleUnitId: InventoryUnitIds.kilogram,
                priceReferenceQuantityAtomic: 1000,
              ),
              variantes: [
                CrearArticuloVarianteCommand(
                  nombre: null,
                  precioVenta: '0.01',
                  costoEstandar: '0',
                ),
              ],
            ),
          );
          final product = (await h.db.select(h.db.products).get()).last;
          final free = (await h.products.snapshot(
            product.id,
          )).variantes.single.id;
          await _sale(h, [free], measured: '0.001');
          expect((await read()).ranking.rows.single.purchases, 2);
        },
      );

      test(
        'compradores sin programa/tarjeta, búsqueda completa, puestos y tres órdenes estables',
        () async {
          await h.prepare();
          await cards
              .service(h, caps: h.capabilities)
              .saveProgram(
                SaveLoyaltyProgramCommand(
                  program: null,
                  base: await h.cards.program(),
                ),
              );
          final ids = <String>[];
          for (var i = 0; i < 13; i++) {
            ids.add(
              await h.clients.crearCliente(
                CrearClienteCommand(
                  nombre: 'José ${i.toString().padLeft(2, '0')}',
                  telefono: '+52 (55) 0000-${i.toString().padLeft(4, '0')}',
                ),
              ),
            );
            await _sale(h, [h.variantId], customer: ids.last);
          }
          final first = await read();
          expect(first.ranking.totalFiltered, 13);
          expect(first.ranking.rows, hasLength(10));
          expect(first.metrics.earningCustomers, 0);
          final page2 = await read(page: 1);
          expect(page2.ranking.rows.map((r) => r.position), [11, 12, 13]);
          final found = await read(search: '0012');
          expect(found.ranking.rows.single.customerId, ids.last);
          expect(found.ranking.rows.single.position, 13);
          expect(found.ranking.totalFiltered, 1);
          expect(
            found.metrics.registeredCustomers,
            first.metrics.registeredCustomers,
          );
          expect((await read(search: '+()-')).ranking.rows, isEmpty);
          expect((await read(search: 'JOSE')).ranking.totalFiltered, 13);
          expect((await read(page: 999)).ranking.rows, isEmpty);
          await _sale(h, [h.variantId], customer: ids.last);
          for (final order in LoyaltyRankOrder.values.take(2)) {
            expect(
              (await read(order: order)).ranking.rows.first.customerId,
              ids.last,
            );
          }
          final generated = await read(order: LoyaltyRankOrder.generatedPoints);
          expect(generated.ranking.rows.first.customerId, ids.first);
        },
      );

      test(
        'confirmación, bordes locales, futuro y ajustes posteriores al periodo',
        () async {
          await h.prepare();
          final dates = [
            DateTime(2026, 11, 30, 23, 59, 59),
            DateTime(2026, 12),
            DateTime(2026, 12, 19, 12),
            DateTime(2026, 12, 19, 12, 0, 1),
            DateTime(2027),
          ];
          final confirmations = <EventRecord>[];
          for (final at in dates) {
            final e = await _sale(h, [h.variantId]);
            await (h.db.update(h.db.events)
                  ..where((t) => t.eventId.equals(e.eventId)))
                .write(EventsCompanion(createdAtLocal: Value(at)));
            confirmations.add(e);
            await (h.db.update(
              h.db.sales,
            )..where((t) => t.id.equals(e.aggregateId))).write(
              SalesCompanion(
                createdAtLocal: Value(DateTime(2020)),
                updatedAtLocal: Value(DateTime(2029)),
              ),
            );
          }
          repo = LoyaltyOverviewRepositoryImpl(
            h.db,
            mode: mode,
            clock: () => DateTime(2026, 12, 19, 12),
          );
          var r = await read(period: const LoyaltyPeriod.thisMonth());
          expect(r.ranking.rows.single.purchases, 2);
          expect(r.metrics.generatedAtoms, _points(8));
          expect(r.ranking.rows.single.lastPurchaseAt, dates[2]);
          expect(
            (await read(
              period: const LoyaltyPeriod.today(),
            )).ranking.rows.single.purchases,
            1,
          );
          expect(
            (await read(
              period: const LoyaltyPeriod.last30Days(),
            )).ranking.rows.single.purchases,
            3,
          );
          final historical = LoyaltyPeriod.custom(
            firstDay: DateTime(2026, 12, 1),
            lastDay: DateTime(2026, 12, 1),
          );
          expect(
            (await read(period: historical)).ranking.rows.single.purchases,
            1,
          );
          await _adjust(h, confirmations[1].aggregateId, voidSale: true);
          r = await read(period: historical);
          expect(r.ranking.rows, isEmpty);
          expect(r.metrics.generatedAtoms, _points(4));
          expect(r.metrics.currentBalance.available, _points(16));
        },
      );

      test(
        'program/card conflict, clientes inactivos y ventas inutilizables',
        () async {
          await h.prepare();
          await h.earn();
          final movement =
              (await h.db.select(h.db.loyaltyMovements).get()).single;
          for (final state in ['card_conflict', 'program_conflict']) {
            await (h.db.update(h.db.loyaltyMovements)
                  ..where((t) => t.id.equals(movement.id)))
                .write(LoyaltyMovementsCompanion(state: Value(state)));
            final r = await read();
            expect(r.metrics.generatedAtoms, BigInt.zero);
            expect(r.metrics.currentBalance.blocked, _points(4));
            expect(r.ranking.rows.single.purchases, 1);
            await _sameBalance(h, r);
          }
          await (h.db.update(h.db.clientes)
                ..where((t) => t.id.equals(h.customerId)))
              .write(const ClientesCompanion(active: Value(false)));
          expect((await read()).ranking.rows, isEmpty);
          expect((await read()).metrics.registeredCustomers, 1);
          await (h.db.update(h.db.clientes)
                ..where((t) => t.id.equals(h.customerId)))
              .write(const ClientesCompanion(active: Value(true)));
          for (final status in ['rejected', 'conflict']) {
            await (h.db.update(h.db.events)
                  ..where((t) => t.eventId.equals(movement.id)))
                .write(EventsCompanion(deliveryStatus: Value(status)));
            expect((await read()).ranking.rows, isEmpty);
            expect((await read()).metrics.evaluatedPurchases, 0);
          }
        },
      );

      test(
        'reactividad coherente de nombre/teléfono, programa, saldo y cancelación',
        () async {
          await h.prepare();
          await h.earn();
          var reads = 0;
          repo = LoyaltyOverviewRepositoryImpl(
            h.db,
            mode: mode,
            clock: () {
              reads++;
              return DateTime.now();
            },
          );
          final stream = StreamIterator(
            repo.watchOverview(
              LoyaltyOverviewQuery(period: _all, search: '00123'),
            ),
          );
          addTearDown(stream.cancel);
          expect(await stream.moveNext(), isTrue);
          expect(stream.current.ranking.rows, isEmpty);
          await h.db.transaction(() async {
            await (h.db.update(
              h.db.clientes,
            )..where((t) => t.id.equals(h.customerId))).write(
              const ClientesCompanion(
                nombre: Value('José nuevo'),
                telefono: Value('+52 (00123)'),
              ),
            );
            await (h.db.update(h.db.loyaltyMovements)).write(
              LoyaltyMovementsCompanion(
                pointsAtoms: Value(_points(11).toString()),
              ),
            );
          });
          final r = await _until(stream, (r) => r.ranking.rows.isNotEmpty);
          expect(r.ranking.rows.single.nombre, 'José nuevo');
          expect(r.metrics.generatedAtoms, _points(11));
          expect(r.ranking.rows.single.currentBalance.available, _points(11));
          final nextSale = await _sale(h, [h.variantId]);
          await _until(stream, (r) => r.ranking.rows.single.purchases == 2);
          final intent = await h.intent();
          await h.loyaltyCommands.redeem(intent);
          final redeemed = await _until(
            stream,
            (r) => r.metrics.redemptions == 1,
          );
          expect(redeemed.metrics.currentBalance.available, _points(12));
          await _adjust(h, nextSale.aggregateId, voidSale: true);
          final returned = await _until(
            stream,
            (r) => r.ranking.rows.single.purchases == 1,
          );
          // El servicio real reconstruye el libro y sustituye el 11 inyectado
          // arriba por los 4 puntos históricos originales de la primera venta.
          expect(returned.metrics.generatedAtoms, _points(8));
          expect(returned.metrics.currentBalance.available, _points(1));
          await h.history.updateEventSyncStatus(
            intent.id,
            'conflict',
            rejectionReason: 'Ensayo',
          );
          final conflicted = await _until(
            stream,
            (r) => r.metrics.redemptions == 0,
          );
          expect(conflicted.metrics.currentBalance.available, _points(4));
          await h.program(20);
          final changed = await _until(
            stream,
            (r) => r.program?.targetPoints == 20,
          );
          expect(changed.metrics.readyCustomers, 0);
          await stream.cancel();
          await Future<void>.delayed(const Duration(milliseconds: 20));
          final afterCancel = reads;
          await (h.db.update(
            h.db.clientes,
          )).write(const ClientesCompanion(telefono: Value('00555')));
          await Future<void>.delayed(const Duration(milliseconds: 30));
          expect(reads, afterCancel);
          // Sustituir el filtro crea otro stream y nunca vuelve a emitir el anterior.
          expect((await read(search: '00555')).ranking.rows, hasLength(1));
        },
      );

      test(
        'canjes se fechan por payload histórico y no por meta/fecha actuales',
        () async {
          await h.prepare();
          await h.earn();
          final intent = await h.intent();
          await h.loyaltyCommands.redeem(intent);
          final event = (await h.db.eventDao.obtenerEventoPorId(intent.id))!;
          final payload = LoyaltyPointsRedeemedPayload.fromJson(
            Map<String, Object?>.from(jsonDecode(event.payload) as Map),
          );
          final historical = LoyaltyPointsRedeemedPayload.fromJson({
            ...payload.toJson(),
            'occurred_at_ms': DateTime(
              2026,
              11,
              30,
              23,
              59,
              59,
            ).millisecondsSinceEpoch,
          });
          await (h.db.update(
            h.db.events,
          )..where((t) => t.eventId.equals(intent.id))).write(
            EventsCompanion(
              payload: Value(jsonEncode(historical.toJson())),
              createdAtLocal: Value(DateTime(2026, 12, 19)),
            ),
          );
          repo = LoyaltyOverviewRepositoryImpl(
            h.db,
            mode: mode,
            clock: () => DateTime(2026, 12, 19, 12),
          );
          var r = await read(period: const LoyaltyPeriod.thisMonth());
          expect(r.metrics.redemptions, 0);
          expect(r.metrics.currentBalance.available, _points(1));
          r = await read(
            period: LoyaltyPeriod.custom(
              firstDay: DateTime(2026, 11, 30),
              lastDay: DateTime(2026, 11, 30),
            ),
          );
          expect(r.metrics.redemptions, 1);
          expect(r.metrics.redeemedAtoms, _points(3));
          await _sameBalance(h, r);
        },
      );

      test(
        'cada orden compara su medida y desempata por nombre normalizado/UUID',
        () async {
          await h.prepare();
          final ten = (await h.create(
            tracked: false,
            standardCost: '0',
          )).variantId;
          final z = await h.clients.crearCliente(
            const CrearClienteCommand(nombre: 'Zulu'),
          );
          final b = await h.clients.crearCliente(
            const CrearClienteCommand(nombre: 'Beta'),
          );
          await _sale(h, [ten, ten], customer: z);
          await _sale(h, [ten], customer: b);
          await h.earn();
          await h.earn();
          expect((await read()).ranking.rows.first.customerId, h.customerId);
          expect(
            (await read(
              order: LoyaltyRankOrder.netAmount,
            )).ranking.rows.map((r) => r.customerId),
            [h.customerId, z, b],
          );
          expect(
            (await read(
              order: LoyaltyRankOrder.generatedPoints,
            )).ranking.rows.map((r) => r.customerId),
            [z, b, h.customerId],
          );
          await (h.db.update(
            h.db.clientes,
          )).write(const ClientesCompanion(nombre: Value('Ána')));
          final tied = await read(order: LoyaltyRankOrder.netAmount);
          final expected = [h.customerId, z]..sort();
          expect(tied.ranking.rows.take(2).map((r) => r.customerId), expected);
        },
      );

      test(
        'BigInt conserva átomos enormes y promedio racional sin redondeo',
        () async {
          await h.prepare();
          await h.earn();
          final enormous = BigInt.parse('999999999999999999999999999999999999');
          await (h.db.update(h.db.loyaltyMovements)).write(
            LoyaltyMovementsCompanion(pointsAtoms: Value(enormous.toString())),
          );
          final r = await read();
          expect(r.metrics.generatedAtoms, enormous);
          expect(r.metrics.average!.numeratorAtoms, enormous);
          expect(r.metrics.average!.denominatorPurchases, BigInt.one);
          await _sameBalance(h, r);
        },
      );

      test(
        'importe neto agregado exacto por encima del rango seguro de double',
        () async {
          await h.prepare();
          await h.commands.crearArticulo(
            CrearArticuloCommand.conVariantes(
              nombre: 'Importe máximo',
              variantes: [
                CrearArticuloVarianteCommand(
                  nombre: null,
                  precioVenta: '90071992547409.91',
                  costoEstandar: '0',
                ),
              ],
            ),
          );
          final product = (await h.db.select(h.db.products).get()).last;
          final variant = (await h.products.snapshot(
            product.id,
          )).variantes.single.id;
          await _sale(h, [variant]);
          await _sale(h, [variant]);
          final r = await read();
          expect(
            r.ranking.rows.single.netMinor,
            BigInt.parse('18014398509481982'),
          );
          expect(
            r.metrics.generatedAtoms,
            BigInt.parse('18014398509481982') * BigInt.from(1000000),
          );
          await _sameBalance(h, r);
        },
      );

      test(
        'el reloj incorpora una confirmación futura sin escrituras adicionales',
        () async {
          await h.prepare();
          final event = await _sale(h, [h.variantId]);
          final future = DateTime.now().add(const Duration(seconds: 2));
          await (h.db.update(h.db.events)
                ..where((t) => t.eventId.equals(event.eventId)))
              .write(EventsCompanion(createdAtLocal: Value(future)));
          final stream = StreamIterator(
            repo.watchOverview(LoyaltyOverviewQuery(period: _all)),
          );
          addTearDown(stream.cancel);
          expect(await stream.moveNext(), isTrue);
          expect(stream.current.ranking.rows, isEmpty);
          final r = await _until(stream, (r) => r.ranking.rows.isNotEmpty);
          expect(r.ranking.rows.single.purchases, 1);
          expect(r.metrics.evaluatedPurchases, 1);
        },
      );

      test(
        'errores de datos se propagan; no se sustituyen por indicadores cero',
        () async {
          await h.prepare();
          final program =
              (await h.db.select(h.db.loyaltyPrograms).get()).single;
          await h.db
              .update(h.db.loyaltyPrograms)
              .write(const LoyaltyProgramsCompanion(programJson: Value('{}')));
          await expectLater(read(), throwsFormatException);
          await h.db
              .update(h.db.loyaltyPrograms)
              .write(
                LoyaltyProgramsCompanion(
                  programJson: Value(program.programJson),
                ),
              );
          expect((await read()).program!.name, 'Frecuentes');
        },
      );

      test(
        'sin escrituras/red al leer/buscar/ordenar/paginar; checkpoint del origen local',
        () async {
          await h.prepare();
          await h.earn();
          final pulled = DateTime(2026, 12, 18, 14);
          await h.db.syncCheckpointDao.actualizarLastFullPullServerSequence(
            7,
            pulledAt: pulled,
          );
          await h.db
              .into(h.db.syncCheckpoints)
              .insert(
                SyncCheckpointsCompanion.insert(
                  checkpointId: 'old_origin',
                  lastFullPullAt: Value(DateTime(2027)),
                ),
              );
          final before = await _contents(h.db);
          final caps = h.capabilities.reads;
          var attempts = 0;
          await h.db.customStatement('PRAGMA query_only=ON');
          await HttpOverrides.runZoned(
            () async {
              final r = await read();
              expect(r.context.serverSync, mode == AppMode.serverSync);
              expect(
                r.context.lastFullPullAt,
                mode == AppMode.serverSync ? pulled : isNull,
              );
              await read(search: 'Ana');
              await read(order: LoyaltyRankOrder.netAmount, page: 9);
              expect(await _contents(h.db), before);
            },
            createHttpClient: (_) {
              attempts++;
              throw StateError('El lector no debe crear clientes HTTP');
            },
          );
          expect(attempts, 0);
          expect(h.capabilities.reads, caps);
          await h.db.customStatement('PRAGMA query_only=OFF');
          await (h.db.delete(
            h.db.syncCheckpoints,
          )..where((t) => t.checkpointId.equals('full_pull'))).go();
          expect((await read()).context.lastFullPullAt, isNull);
        },
      );
    });
  }
  test(
    'cantidad de SELECTs constante con 1 y 16 compradores (sin N+1)',
    () async {
      final counter = _QueryCounter();
      final db = AppDatabase.forTesting(
        NativeDatabase.memory().interceptWith(counter),
      );
      final h = LoyaltyRedemptionHarness(database: db);
      addTearDown(h.db.close);
      addTearDown(h.config.dispose);
      await h.prepare();
      await h.earn();
      final repo = LoyaltyOverviewRepositoryImpl(db, mode: AppMode.standalone);
      Future<int> count() async {
        counter.selects = 0;
        await repo.watchOverview(LoyaltyOverviewQuery(period: _all)).first;
        return counter.selects;
      }

      final one = await count();
      for (var i = 0; i < 15; i++) {
        final id = await h.clients.crearCliente(
          CrearClienteCommand(nombre: 'Cliente $i'),
        );
        await _sale(h, [h.variantId], customer: id);
      }
      expect(await count(), one);
      expect(
        one,
        9,
      ); // Invalidación + seis orígenes + dos guardas de revisión (una
      // dentro del snapshot). Nunca un saldo por cliente.
    },
  );
}

Future<EventRecord> _sale(
  LoyaltyRedemptionHarness h,
  List<String> variants, {
  String? customer,
  bool credit = false,
  String? measured,
}) async {
  for (final v in variants) {
    await h.drafts.agregar(
      AgregarProductoBorradorCommand(
        variantId: v,
        measuredQuantity: measured,
        expectedUnitId: measured == null ? null : InventoryUnitIds.kilogram,
      ),
    );
  }
  final d = (await h.db.saleDao.findDraft(
    h.context.userId,
    h.context.deviceId,
  ))!;
  final id =
      await VentaCommandService(
        drafts: h.db.saleDao,
        products: h.products,
        inventory: h.inventory,
        events: h.events,
        context: h.context,
        clientes: h.clientes,
        loyalty: h.loyaltyCommands,
      ).confirmar(
        ConfirmarVentaCommand(
          saleId: d.id,
          expectedDraftEventId: d.lastEventId!,
          expectedTotalMinor: d.totalMinor,
          clienteId: customer ?? h.customerId,
          paymentMethod: credit ? 'credit' : 'cash',
        ),
      );
  return (await h.db.eventDao.obtenerEventoPorId(id))!;
}

Future<void> _adjust(
  LoyaltyRedemptionHarness h,
  String saleId, {
  int quantity = 1,
  int revision = 0,
  bool voidSale = false,
}) async {
  h.config.update(h.config.config.copyWith(cashEnabled: false));
  final p =
      await PrepareSaleAdjustment(
        h.adjustments,
        DriftCashProjectionStore(h.db),
      ).call(
        saleId: saleId,
        expectedRevision: revision,
        voidSale: voidSale,
        reason: 'Ensayo',
        action: 'refund_completed',
        selections: {
          (await h.db.saleDao.items(saleId)).first.id: (
            quantity: quantity,
            destination: 'untracked',
          ),
        },
      );
  if (voidSale) {
    await h.adjustments.anular(
      AnularVentaCommand(
        payload: VentaAnuladaPayload.fromJson(p.toJson()),
        userId: h.context.userId,
        deviceId: h.context.deviceId,
      ),
    );
  } else {
    await h.adjustments.devolver(
      RegistrarDevolucionVentaCommand(
        payload: DevolucionVentaRegistradaPayload.fromJson(p.toJson()),
        userId: h.context.userId,
        deviceId: h.context.deviceId,
      ),
    );
  }
}

Future<void> _sameBalance(LoyaltyRedemptionHarness h, LoyaltyOverview r) async {
  final ficha = await h.loyalty.watchBalance(h.customerId).first;
  expect(r.metrics.currentBalance.available, ficha.available);
  expect(r.metrics.currentBalance.pending, ficha.pending);
  expect(r.metrics.currentBalance.blocked, ficha.blocked);
  for (final row in r.ranking.rows.where((r) => r.customerId == h.customerId)) {
    expect(row.currentBalance.available, ficha.available);
    expect(row.currentBalance.pending, ficha.pending);
    expect(row.currentBalance.blocked, ficha.blocked);
  }
}

Future<LoyaltyOverview> _until(
  StreamIterator<LoyaltyOverview> stream,
  bool Function(LoyaltyOverview) predicate,
) async {
  while (await stream.moveNext().timeout(const Duration(seconds: 10))) {
    if (predicate(stream.current)) return stream.current;
  }
  throw StateError('El stream terminó antes del cambio esperado');
}

Future<Map<String, Object?>> _contents(AppDatabase db) async {
  final tables = await db
      .customSelect(
        "SELECT name FROM sqlite_master WHERE type='table' ORDER BY name",
      )
      .get();
  return {
    for (final t in tables)
      t.read<String>('name'):
          (await db
                  .customSelect(
                    'SELECT * FROM "${t.read<String>('name')}" ORDER BY rowid',
                  )
                  .get())
              .map((r) => r.data)
              .toList(),
  };
}

class _QueryCounter extends QueryInterceptor {
  int selects = 0;
  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    selects++;
    return executor.runSelect(statement, args);
  }
}
