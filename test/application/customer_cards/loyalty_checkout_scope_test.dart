import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/commands/clientes/crear_cliente_command.dart';
import 'package:pos_flutter/application/commands/creditos/credito_command_service.dart';
import 'package:pos_flutter/application/commands/creditos/registrar_abono_command.dart';
import 'package:pos_flutter/application/commands/ventas/agregar_producto_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/confirmar_venta_command.dart';
import 'package:pos_flutter/application/commands/ventas/venta_command_service.dart';
import 'package:pos_flutter/application/sync/payloads/venta_confirmada_payload.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/drift/drift_customer_credit_store.dart';
import 'package:uuid/uuid.dart';
import '../../support/loyalty_redemption_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final mode in AppMode.values) {
    group(mode.name, () {
      late LoyaltyRedemptionHarness h;
      late _CheckoutQueries queries;
      late VentaCommandService sales;
      setUp(() async {
        queries = _CheckoutQueries();
        h = LoyaltyRedemptionHarness(
          mode: mode,
          database: AppDatabase.forTesting(
            NativeDatabase.memory().interceptWith(queries),
          ),
        );
        await h.prepare();
        sales = VentaCommandService(
          drafts: h.db.saleDao,
          products: h.products,
          inventory: h.inventory,
          events: h.events,
          context: h.context,
          clientes: h.clientes,
          loyalty: h.loyaltyCommands,
        );
      });
      tearDown(() async {
        await h.db.close();
        await h.config.dispose();
      });

      test(
        '${mode.name}: cash checkout never replays historical sale events',
        () async {
          for (var i = 0; i < 40; i++) {
            await h.earn();
          }
          await h.loyaltyCommands.redeem(await h.intent());
          final historical = (await h.db.select(h.db.loyaltyMovements).get())
              .map((m) => m.id)
              .toSet();
          queries.saleEvents.clear();
          await h.earn();
          expect(queries.saleEvents.intersection(historical), isEmpty);
          expect(
            (await h.loyalty.watchBalance(h.customerId).first).availableText,
            '161',
          );
          if (mode == AppMode.serverSync) {
            final event = queries.saleEvents.single;
            queries.saleEvents.clear();
            await h.history.updateEventSyncStatus(
              event,
              'delivered',
              serverSequence: 1,
            );
            expect(queries.saleEvents.intersection(historical), isEmpty);
            expect(
              (await h.db.select(h.db.loyaltyMovements).get())
                  .singleWhere((m) => m.id == event)
                  .lastServerSequence,
              1,
            );
          }
          final before = await h.loyalty.watchMovements(h.customerId).first;
          await h.loyalty.rebuild();
          expect(await h.loyalty.watchMovements(h.customerId).first, before);
        },
      );

      test(
        '${mode.name}: checkout without customer does not replay points history',
        () async {
          await h.earn();
          final prior = await h.loyalty.watchMovements(h.customerId).first;
          await h.drafts.agregar(
            AgregarProductoBorradorCommand(variantId: h.variantId),
          );
          final draft = (await h.db.saleDao.findDraft(
            h.context.userId,
            h.context.deviceId,
          ))!;
          queries.saleEvents.clear();
          await sales.confirmar(
            ConfirmarVentaCommand(
              saleId: draft.id,
              expectedDraftEventId: draft.lastEventId!,
              expectedTotalMinor: draft.totalMinor,
            ),
          );
          expect(
            queries.saleEvents.intersection(prior.map((m) => m['id']).toSet()),
            isEmpty,
          );
          expect(await h.loyalty.watchMovements(h.customerId).first, prior);
        },
      );

      test(
        '${mode.name}: credit FIFO, partial payments, advances and redemption agree with rebuild',
        () async {
          // Another customer's credit must never be replayed by this account's FIFO.
          final other = await h.clients.crearCliente(
            const CrearClienteCommand(nombre: 'Otro'),
          );
          final customer = h.customerId;
          h.customerId = other;
          await h.earn(credit: true);
          final otherEvent =
              (await h.loyalty.watchMovements(other).first).single['id'];
          h.customerId = customer;
          queries.saleEvents.clear();
          await h.earn(credit: true);
          await h.earn(credit: true);
          expect(queries.saleEvents, isNot(contains(otherEvent)));
          final payments = CreditoCommandService(
            store: DriftCustomerCreditStore(h.db),
            clientes: h.clientes,
            events: h.events,
            context: h.context,
          );
          Future<String> pay(int amount) => payments.registrarAbono(
            RegistrarAbonoCommand(
              id: const Uuid().v4(),
              clienteId: customer,
              amountMinor: amount,
              method: 'cash',
            ),
          );
          await pay(999);
          expect(
            (await h.loyalty.watchBalance(customer).first).pendingText,
            '8',
          );
          final settled = await pay(1);
          expect(
            (await h.loyalty.watchBalance(customer).first).availableText,
            '4',
          );
          expect(
            (await h.loyalty.watchBalance(customer).first).pendingText,
            '4',
          );
          await h.loyaltyCommands.redeem(await h.intent());
          await h.history.updateEventSyncStatus(
            settled,
            'rejected',
            rejectionReason: 'Ensayo',
          );
          expect(
            (await h.loyalty.watchBalance(customer).first).availableText,
            '-3',
          );
          expect(
            (await h.loyalty.watchBalance(customer).first).pendingText,
            '8',
          );
          await h.history.updateEventSyncStatus(
            settled,
            mode == AppMode.standalone ? 'not_required' : 'pending',
          );
          await pay(2000); // Pays the second credit and leaves a $10 advance.
          await h.earn(
            credit: true,
          ); // Advance releases its points immediately.
          expect(
            (await h.loyalty.watchBalance(customer).first).availableText,
            '9',
          );
          expect(
            (await h.loyalty.watchBalance(customer).first).pendingText,
            '0',
          );
          expect(queries.saleEvents, isNot(contains(otherEvent)));
          final before = await h.loyalty.watchMovements(customer).first;
          await h.loyalty.rebuild();
          expect(await h.loyalty.watchMovements(customer).first, before);
          expect((await h.loyalty.watchBalance(other).first).pendingText, '4');
        },
      );

      test(
        '${mode.name}: points failure rolls back checkout and permits one retry',
        () async {
          await h.drafts.agregar(
            AgregarProductoBorradorCommand(variantId: h.variantId),
          );
          final draft = (await h.db.saleDao.findDraft(
            h.context.userId,
            h.context.deviceId,
          ))!;
          queries.failPoints = true;
          final command = ConfirmarVentaCommand(
            saleId: draft.id,
            expectedDraftEventId: draft.lastEventId!,
            expectedTotalMinor: draft.totalMinor,
            clienteId: h.customerId,
          );
          await expectLater(sales.confirmar(command), throwsStateError);
          expect(
            (await h.db.saleDao.findById(draft.id))!.status.name,
            'borrador',
          );
          expect(await h.db.select(h.db.salePayments).get(), isEmpty);
          expect(await h.db.select(h.db.loyaltyMovements).get(), isEmpty);
          queries.failPoints = false;
          // The failed command did not consume the draft or publish a confirmation.
          await sales.confirmar(command);
          expect(await h.db.select(h.db.salePayments).get(), hasLength(1));
          expect(await h.db.select(h.db.loyaltyMovements).get(), hasLength(1));
        },
      );
    });
  }
}

class _CheckoutQueries extends QueryInterceptor {
  final saleEvents = <String>{};
  bool failPoints = false;
  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    final rows = await executor.runSelect(statement, args);
    for (final row in rows) {
      if (row['event_type'] == VentaConfirmadaPayload.eventType) {
        saleEvents.add(row['event_id'] as String);
      }
    }
    return rows;
  }

  @override
  Future<int> runInsert(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (failPoints && statement.contains('loyalty_movements')) {
      throw StateError('Falla de puntos inyectada');
    }
    return executor.runInsert(statement, args);
  }
}
