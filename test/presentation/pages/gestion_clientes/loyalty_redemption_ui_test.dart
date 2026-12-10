import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/commands/customer_cards/customer_loyalty_command_service.dart';
import 'package:pos_flutter/application/sync/projections/customer_card_store.dart';
import 'package:pos_flutter/application/sync/projections/customer_loyalty_store.dart';
import 'package:pos_flutter/core/di/injection.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/repositories/cliente_repository_impl.dart';
import 'package:pos_flutter/domain/repositories/cliente_repository.dart';
import 'package:pos_flutter/presentation/pages/gestion_clientes/customer_cards/customer_loyalty_panel.dart';
import '../../../support/loyalty_redemption_harness.dart';

void main() {
  late LoyaltyRedemptionHarness h;
  setUp(() {
    h = LoyaltyRedemptionHarness(
      database: AppDatabase.forTesting(
        DatabaseConnection(
          NativeDatabase.memory(),
          closeStreamsSynchronously: true,
        ),
      ),
    );
    getIt.registerSingleton<CustomerLoyaltyStore>(h.loyalty);
    getIt.registerSingleton<CustomerCardStore>(h.cards);
    getIt.registerSingleton<CustomerLoyaltyCommandService>(h.loyaltyCommands);
    getIt.registerSingleton<ClienteRepository>(
      ClienteRepositoryImpl(h.db.clienteDao),
    );
  });
  tearDown(() async {
    await getIt.reset();
    await h.db.close();
    await h.config.dispose();
  });
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 6; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
  }

  Future<void> show(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CustomerLoyaltyPanel(
              clienteId: h.customerId,
              showHistory: true,
            ),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets(
    'oculta botón antes de la meta; cancelar conserva puntos; confirmar descuenta y registra',
    (tester) async {
      await tester.runAsync(() => h.prepare());
      await show(tester);
      expect(find.text('Canjear 3 puntos'), findsNothing);
      final earning = h.earn();
      await settle(tester);
      await earning;
      await settle(tester);
      expect(find.text('Canjear 3 puntos'), findsOneWidget);
      await tester.tap(find.text('Canjear 3 puntos'));
      await settle(tester);
      expect(find.text('Saldo restante: 1 puntos'), findsOneWidget);
      expect(find.text('Beneficio: Café de regalo'), findsOneWidget);
      expect(
        (await tester.runAsync(
          () => h.db.select(h.db.events).get(),
        ))!.where((e) => e.eventType == 'loyalty_points_redeemed'),
        isEmpty,
      );
      await tester.tap(find.text('Cancelar'));
      await settle(tester);
      expect(
        (await tester.runAsync(
          () => h.db.select(h.db.events).get(),
        ))!.where((e) => e.eventType == 'loyalty_points_redeemed'),
        isEmpty,
      );
      await tester.tap(find.text('Canjear 3 puntos'));
      await settle(tester);
      await tester.tap(find.widgetWithText(FilledButton, 'Confirmar canje'));
      await tester.tap(find.widgetWithText(FilledButton, 'Confirmar canje'));
      await settle(tester);
      expect(find.text('Canjear 3 puntos'), findsNothing);
      expect(find.text('Puntos disponibles: 1'), findsOneWidget);
      expect(find.textContaining('Canje: -3 puntos'), findsOneWidget);
      final rows = await tester.runAsync(() => h.db.select(h.db.events).get());
      expect(
        rows!.where((r) => r.eventType == 'loyalty_points_redeemed'),
        hasLength(1),
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets(
    'con dos metas el botón continúa disponible y solo canjea una por confirmación',
    (tester) async {
      await tester.runAsync(() async {
        await h.prepare();
        await h.earn();
        await h.earn();
      });
      await show(tester);
      await tester.tap(find.text('Canjear 3 puntos'));
      await settle(tester);
      expect(find.text('Saldo restante: 5 puntos'), findsOneWidget);
      await tester.tap(find.widgetWithText(FilledButton, 'Confirmar canje'));
      await settle(tester);
      expect(find.text('Puntos disponibles: 5'), findsOneWidget);
      expect(find.text('Canjear 3 puntos'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('si cambia la meta durante la confirmación no guarda el canje', (
    tester,
  ) async {
    await tester.runAsync(() async {
      await h.prepare();
      await h.earn();
    });
    await show(tester);
    await tester.tap(find.text('Canjear 3 puntos'));
    await settle(tester);
    final changingProgram = h.program(4);
    await settle(tester);
    await changingProgram;
    await tester.tap(find.widgetWithText(FilledButton, 'Confirmar canje'));
    await settle(tester);
    expect(find.textContaining('El programa cambió'), findsOneWidget);
    expect(
      await tester.runAsync(() => h.db.select(h.db.events).get()),
      isNotEmpty,
    );
    await tester.tap(find.text('Cancelar'));
    await settle(tester);
    expect(find.text('Canjear 4 puntos'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
