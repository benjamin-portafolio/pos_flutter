import '../../support/historical_line_pricing_schema.dart';
import 'package:sqlite3/sqlite3.dart' as sql;
import 'package:pos_flutter/data/local/drift/recognized_customer_card_sql.dart';
import 'package:pos_flutter/data/local/drift/customer_card_schema.dart';
import 'package:pos_flutter/application/sync/payloads/customer_card_batch_issued_payload.dart';
import 'package:pos_flutter/application/sync/payloads/devolucion_venta_registrada_payload.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:uuid/uuid.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/commands/clientes/cliente_command_service.dart';
import 'package:pos_flutter/application/commands/clientes/crear_cliente_command.dart';
import 'package:pos_flutter/application/commands/customer_cards/customer_loyalty_command_service.dart';
import 'package:pos_flutter/application/commands/customer_cards/assign_customer_card_command.dart';
import 'package:pos_flutter/application/commands/customer_cards/enroll_customer_card_command.dart';
import 'package:pos_flutter/application/commands/customer_cards/select_sale_customer_command.dart';
import 'package:pos_flutter/application/commands/customer_cards/save_loyalty_program_command.dart';
import 'package:pos_flutter/application/commands/ventas/agregar_producto_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/confirmar_venta_command.dart';
import 'package:pos_flutter/application/commands/ventas/venta_command_service.dart';
import 'package:pos_flutter/application/commands/ventas/prepare_sale_adjustment.dart';
import 'package:pos_flutter/application/commands/ventas/registrar_devolucion_venta_command.dart';
import 'package:pos_flutter/application/commands/creditos/credito_command_service.dart';
import 'package:pos_flutter/application/commands/creditos/registrar_abono_command.dart';
import 'package:pos_flutter/application/sync/supplier_replenishment_availability.dart';
import 'package:pos_flutter/application/sync/sync_endpoint_config.dart';
import 'package:pos_flutter/application/sync/models/sync_event.dart';
import 'package:pos_flutter/application/sync/payloads/venta_confirmada_payload.dart';
import 'package:pos_flutter/domain/customer_cards/loyalty_program.dart';
import 'package:pos_flutter/domain/customer_cards/loyalty_calculator.dart';
import 'package:pos_flutter/domain/customer_cards/loyalty_ledger.dart';
import 'package:pos_flutter/domain/customer_cards/customer_card_code.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/drift/drift_customer_credit_store.dart';
import 'package:pos_flutter/data/local/drift/drift_cash_projection_store.dart';
import 'package:pos_flutter/data/local/drift/offer_pricing_schema.dart';
import 'package:pos_flutter/data/local/recovery/drift_recovery_snapshot_source.dart';
import 'package:pos_flutter/application/recovery/recovery_cancellation.dart';
import 'package:pos_flutter/application/recovery/recovery_customer_loyalty_validator.dart';
import '../../support/variant_tracking_harness.dart';
import 'customer_cards_test.dart' as cards;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const uuid = Uuid();
  test('TC namespace and exact fractional/large arithmetic', () {
    expect(
      CustomerCardCode.scan(' tc000000000000000000000001 '),
      'TC000000000000000000000001',
    );
    expect(CustomerCardCode.scan(' tc123456789012 '), 'TC123456789012');
    expect(CustomerCardCode.scan('ＴＣ１２３４５６７８９０１２'), 'TC123456789012');
    for (final n in [0, 1, 11, 13, 23, 25]) {
      expect(
        CustomerCardCode.isCard('TC${List.filled(n, '1').join()}'),
        isFalse,
      );
    }
    expect(CustomerCardCode.scan('００１２３'), '00123');
    expect(() => CustomerCardCode.scan('TC999'), throwsArgumentError);
    expect(CustomerCardCode.isCardPrefix('TC00'), isTrue);
    expect(CustomerCardCode.isCardPrefix('Taza'), isFalse);
    expect(
      LoyaltyCalculator.display(LoyaltyCalculator.points(BigInt.one, 1)),
      '0.00000001',
    );
    expect(
      LoyaltyCalculator.points(
            BigInt.from(9007199254740991),
            9007199254740991,
          ) >
          BigInt.from(9223372036854775807),
      isTrue,
    );
  });
  test(
    'negative margins, missing costs and cumulative measured returns do not inflate points',
    () {
      final lines = [
        LoyaltyLine(
          id: 'a',
          quantity: 3,
          totalMinor: 100,
          costMinor: BigInt.from(67),
        ),
        LoyaltyLine(
          id: 'loss',
          quantity: 1,
          totalMinor: 10,
          costMinor: BigInt.from(20),
        ),
        const LoyaltyLine(
          id: 'unknown',
          quantity: 1,
          totalMinor: 900,
          costMinor: null,
        ),
      ];
      final ledger = LoyaltyLedger.calculate(
        saleEventId: 's',
        rateMicros: 1000000,
        lines: lines,
        returns: [
          const LoyaltyReturn('r1', [LoyaltyReturnLine('a', 1, 33)]),
          const LoyaltyReturn('r2', [LoyaltyReturnLine('loss', 1, 10)]),
          const LoyaltyReturn('r3', [LoyaltyReturnLine('a', 1, 34)]),
          const LoyaltyReturn('r4', [LoyaltyReturnLine('a', 1, 33)]),
        ],
      );
      expect(ledger['s'], BigInt.from(23000000));
      expect(ledger['r2'], BigInt.zero);
      expect(ledger.values.fold(BigInt.zero, (a, b) => a + b), BigInt.zero);
    },
  );
  for (final mode in AppMode.values) {
    test(
      '${mode.name}: enroll, persistent draft, checkout, replay, credit and recovery',
      () async {
        final h = VariantTrackingHarness(mode: mode, isolatedSyncHarness: true);
        addTearDown(() async {
          await h.db.close();
          await h.config.dispose();
        });
        final caps = cards.Capabilities()
          ..value = [
            'customer_cards_v1',
            'customer_card_short_codes_v1',
            'customer_loyalty_v1',
          ];
        final cardService = cards.service(h, caps: caps);
        final clients = ClienteCommandService(
          eventStore: h.events,
          clienteProjectionStore: h.clientes,
          commandContext: h.context,
        );
        final loyalty = CustomerLoyaltyCommandService(
          store: h.loyalty,
          cards: h.cards,
          clientes: h.clientes,
          drafts: h.db.saleDao,
          events: h.events,
          context: h.context,
          customerCommands: clients,
          availability: SupplierReplenishmentAvailability(
            config: h.config,
            endpoint: SyncEndpointConfig(),
            store: caps,
          ),
        );
        await cardService.saveProgram(
          SaveLoyaltyProgramCommand(
            program: LoyaltyProgram(
              name: 'Frecuentes',
              rateMicros: 1000000,
              targetPoints: 20,
              benefit: 'Beneficio',
            ),
            base: null,
          ),
        );
        final batch = await cardService.issue(cards.issue(count: 2));
        final id = await loyalty.enroll(
          EnrollCustomerCardCommand(
            code: batch.cards.first.code,
            nombre: ' Ana ',
            telefono: ' 55 ',
          ),
        );
        final other = await clients.crearCliente(
          const CrearClienteCommand(nombre: 'Otro'),
        );
        await expectLater(
          loyalty.assign(
            AssignCustomerCardCommand(
              code: batch.cards.first.code,
              clienteId: other,
            ),
          ),
          throwsStateError,
        );
        await loyalty.assign(
          AssignCustomerCardCommand(
            code: batch.cards.first.code,
            clienteId: id,
          ),
        );
        expect(
          (await h.db.select(h.db.customerCardAssignments).get()).length,
          1,
        );
        final card = (await h.loyalty.card(batch.cards.first.code))!;
        final draftId = uuid.v4();
        await loyalty.select(
          SelectSaleCustomerCommand(
            saleId: draftId,
            expectedEventId: null,
            clienteId: id,
            cardId: card.cardId,
            assignmentEventId: card.assignmentEventId,
          ),
        );
        final product = await h.create(tracked: false, standardCost: '6');
        await h.drafts.agregar(
          AgregarProductoBorradorCommand(variantId: product.variantId),
        );
        var draft = (await h.db.saleDao.findById(draftId))!;
        expect(draft.clienteId, id);
        final sales = VentaCommandService(
          drafts: h.db.saleDao,
          products: h.products,
          inventory: h.inventory,
          events: h.events,
          context: h.context,
          clientes: h.clientes,
          loyalty: loyalty,
        );
        final eventId = await sales.confirmar(
          ConfirmarVentaCommand(
            saleId: draft.id,
            expectedDraftEventId: draft.lastEventId!,
            expectedTotalMinor: draft.totalMinor,
            clienteId: id,
          ),
        );
        expect((await h.loyalty.watchBalance(id).first).availableText, '4');
        final record = (await h.db.eventDao.obtenerEventoPorId(eventId))!;
        final payload = VentaConfirmadaPayload.fromJson(
          Map<String, Object?>.from(jsonDecode(record.payload) as Map),
        );
        expect(payload.loyalty!.assignmentEventId, card.assignmentEventId);
        await h.processor.apply(
          SyncEvent(
            eventId: record.eventId,
            aggregateType: record.aggregateType,
            aggregateId: record.aggregateId,
            eventType: record.eventType,
            deviceId: record.deviceId,
            userId: record.userId,
            createdAtLocal: record.createdAtLocal,
            baseVersion: 1,
            payload: payload.toJson(),
          ),
        );
        await h.loyalty.rebuild();
        expect((await h.db.select(h.db.loyaltyMovements).get()).length, 1);
        // Frozen historical rate survives program editing.
        await cardService.saveProgram(
          SaveLoyaltyProgramCommand(
            program: LoyaltyProgram(
              name: 'Otro',
              rateMicros: 2000000,
              targetPoints: 20,
              benefit: 'Beneficio',
            ),
            base: await h.cards.program(),
          ),
        );
        await h.loyalty.rebuild();
        expect((await h.loyalty.watchBalance(id).first).availableText, '4');
        // New credit sale earns at the new rate, initially pending.
        await h.drafts.agregar(
          AgregarProductoBorradorCommand(variantId: product.variantId),
        );
        draft = (await h.db.saleDao.findDraft(
          h.context.userId,
          h.context.deviceId,
        ))!;
        final next = draft.id;
        await sales.confirmar(
          ConfirmarVentaCommand(
            saleId: next,
            expectedDraftEventId: draft.lastEventId!,
            expectedTotalMinor: draft.totalMinor,
            clienteId: id,
            paymentMethod: 'credit',
          ),
        );
        expect((await h.loyalty.watchBalance(id).first).pendingText, '8');
        final payments = CreditoCommandService(
          store: DriftCustomerCreditStore(h.db),
          clientes: h.clientes,
          events: h.events,
          context: h.context,
        );
        await payments.registrarAbono(
          RegistrarAbonoCommand(
            id: uuid.v4(),
            clienteId: id,
            amountMinor: 999,
            method: 'transfer',
          ),
        );
        expect((await h.loyalty.watchBalance(id).first).pendingText, '8');
        final lastPaymentEvent = await payments.registrarAbono(
          RegistrarAbonoCommand(
            id: uuid.v4(),
            clienteId: id,
            amountMinor: 1,
            method: 'transfer',
          ),
        );
        expect((await h.loyalty.watchBalance(id).first).availableText, '12');
        expect((await h.loyalty.watchBalance(id).first).pending, BigInt.zero);
        await h.history.updateEventSyncStatus(
          lastPaymentEvent,
          'rejected',
          rejectionReason: 'Ensayo de rechazo',
        );
        expect((await h.loyalty.watchBalance(id).first).pendingText, '8');
        expect((await h.loyalty.watchBalance(id).first).availableText, '4');
        await h.history.updateEventSyncStatus(
          lastPaymentEvent,
          mode == AppMode.standalone ? 'not_required' : 'pending',
        );
        expect((await h.loyalty.watchBalance(id).first).availableText, '12');

        final adjustment =
            await PrepareSaleAdjustment(
              h.adjustments,
              DriftCashProjectionStore(h.db),
            ).call(
              saleId: next,
              expectedRevision: 0,
              voidSale: false,
              reason: 'Devolución',
              action: 'credit_reduction',
              selections: {
                (await h.db.saleDao.items(next)).single.id: (
                  quantity: 1,
                  destination: 'untracked',
                ),
              },
            );
        await h.adjustments.devolver(
          RegistrarDevolucionVentaCommand(
            payload: DevolucionVentaRegistradaPayload.fromJson(
              adjustment.toJson(),
            ),
            userId: h.context.userId,
            deviceId: h.context.deviceId,
          ),
        );
        expect((await h.loyalty.watchBalance(id).first).availableText, '4');
        final dir = await Directory.systemTemp.createTemp('loyalty-recovery-');
        addTearDown(() => dir.delete(recursive: true));
        final source = DriftRecoverySnapshotSource(h.db);
        final snapshot = await source.capture(
          privateDirectory: dir,
          mode: mode,
          deviceId: h.context.deviceId,
          appRevision: 'loyalty-e2',
          cancellation: RecoveryCancellation(),
        );
        RecoveryCustomerLoyaltyValidator.validate(snapshot);
        snapshot.close();
        if (mode == AppMode.standalone) {
          expect(await h.db.select(h.db.eventRefs).get(), isEmpty);
          expect(caps.reads, 0);
        }
      },
    );
  }
  test(
    'official issuance collision removes dependent ownership before FK replacement',
    () async {
      final h = VariantTrackingHarness(mode: AppMode.serverSync);
      addTearDown(h.db.close);
      addTearDown(h.config.dispose);
      final caps = cards.Capabilities()
        ..value = [
          'customer_cards_v1',
          'customer_card_short_codes_v1',
          'customer_loyalty_v1',
        ];
      final batch = await cards
          .service(h, caps: caps)
          .issue(cards.issue(count: 1));
      final clients = ClienteCommandService(
        eventStore: h.events,
        clienteProjectionStore: h.clientes,
        commandContext: h.context,
      );
      final commands = CustomerLoyaltyCommandService(
        store: h.loyalty,
        cards: h.cards,
        clientes: h.clientes,
        drafts: h.db.saleDao,
        events: h.events,
        context: h.context,
        customerCommands: clients,
        availability: SupplierReplenishmentAvailability(
          config: h.config,
          endpoint: SyncEndpointConfig(),
          store: caps,
        ),
      );
      final customer = await commands.enroll(
        EnrollCustomerCardCommand(
          code: batch.cards.single.code,
          nombre: 'Conservar',
        ),
      );
      final assignment =
          (await h.db.select(h.db.customerCardAssignments).get()).single;
      final officialId = uuid.v4(), officialCard = uuid.v4();
      final local = await h.db.eventDao.obtenerEventoPorId(batch.eventId);
      final payload = Map<String, Object?>.from(
        jsonDecode(local!.payload) as Map,
      );
      payload['intent_id'] = officialId;
      payload['cards'] = [
        {'id': officialCard, 'code': batch.cards.single.code, 'position': 0},
      ];
      await h.remote.applySyncedEvents([
        SyncEvent(
          eventId: uuid.v4(),
          aggregateType: CustomerCardBatchIssuedPayload.aggregateType,
          aggregateId: officialId,
          eventType: CustomerCardBatchIssuedPayload.eventType,
          deviceId: 'other-tablet',
          userId: 'test',
          baseVersion: 1,
          createdAtLocal: DateTime.now().toUtc(),
          createdAtServer: DateTime.now().toUtc(),
          serverSequence: 42,
          deliveryStatus: 'delivered',
          payload: payload,
        ),
      ]);
      expect(
        (await h.loyalty.card(batch.cards.single.code))!.cardId,
        officialCard,
      );
      expect(await h.db.select(h.db.customerCardAssignments).get(), isEmpty);
      expect(
        (await h.db.eventDao.obtenerEventoPorId(
          assignment.createdEventId!,
        ))!.deliveryStatus,
        'conflict',
      );
      expect((await h.clientes.findById(customer))!.nombre, 'Conservar');
      expect(
        await h.db.customSelect('PRAGMA foreign_key_check').get(),
        isEmpty,
      );
    },
  );
  test(
    'v17 migration preserves rows and rollback, then recognizes complete v19',
    () async {
      final dir = await Directory.systemTemp.createTemp('loyalty-migration-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/db');
      final db = AppDatabase.forTesting(NativeDatabase(file));
      await db.customSelect('SELECT 1').get();
      await db.close();
      // Reconstruye el CHECK histórico: la longitud corta no existía en v17.
      final raw = sql.sqlite3.open(file.path);
      removeLinePricingForHistoricalFixture(raw);
      raw.execute('PRAGMA foreign_keys=OFF');
      raw.execute('DROP TABLE loyalty_movements');
      raw.execute('DROP TABLE customer_card_assignments');
      raw.execute('DROP TABLE customer_cards');
      raw.execute(
        recognizedCustomerCardSql.singleWhere(
          (ddl) => ddl.startsWith('CREATE TABLE "customer_cards" '),
        ),
      );
      for (final trigger in customerCardExtraSql.where(
        (s) => s.contains(' ON customer_cards '),
      )) {
        raw.execute(trigger);
      }
      raw.execute('PRAGMA user_version=17');
      raw.execute(
        "INSERT INTO clientes(id,nombre) VALUES('legacy','Conservar')",
      );
      raw.close();
      await expectLater(
        prepareAppDatabase(
          file,
          afterAlterForTesting: (_) => throw StateError('crash'),
        ),
        throwsStateError,
      );
      await prepareAppDatabase(file);
      await prepareAppDatabase(file);
      final migrated = AppDatabase.forTesting(NativeDatabase(file));
      addTearDown(migrated.close);
      expect(
        (await migrated.select(migrated.clientes).get()).single.nombre,
        'Conservar',
      );
      expect(
        await migrated.customSelect('PRAGMA foreign_key_check').get(),
        isEmpty,
      );
    },
  );
}
