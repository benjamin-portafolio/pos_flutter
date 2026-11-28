import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:uuid/uuid.dart';
import 'package:pos_flutter/application/sync/models/sync_event.dart';
import 'package:pos_flutter/application/sync/payloads/caja_abierta_payload.dart';
import 'package:pos_flutter/data/repositories/cash_repository_impl.dart';
import 'package:pos_flutter/presentation/pages/caja/shared_cash_screen.dart';
import '../../../support/cash_harness.dart';
import '../../../support/cash_sync_harness.dart';

void main() {
  testWidgets(
    'conteo offline muestra advertencia, conserva participantes y bloquea más efectivo',
    (tester) async {
      await tester.binding.setSurfaceSize(const Size(1100, 1400));
      addTearDown(() => tester.binding.setSurfaceSize(null));
      final h = CashHarness();
      addTearDown(h.dispose);
      final client = MockClient(
        (_) async => throw StateError('No debe usar red para contar'),
      );
      addTearDown(client.close);
      final sync = CashSyncHarness(h, client);
      final id = const Uuid().v4();
      await sync.applier.applySyncedEvents([
        SyncEvent(
          eventId: const Uuid().v4(),
          aggregateType: 'cash_session',
          aggregateId: id,
          eventType: CajaAbiertaPayload.eventType,
          deviceId: h.context.deviceId,
          userId: 'user',
          createdAtLocal: DateTime.now().toUtc(),
          createdAtServer: DateTime.now().toUtc(),
          serverSequence: 1,
          baseVersion: 1,
          deliveryStatus: 'delivered',
          payload: CajaAbiertaPayload(
            openingMinor: 10000,
            openedAtMs: 1,
            sharedName: 'Mostrador',
          ).toJson(),
        ),
      ]);
      await tester.pumpWidget(
        MaterialApp(
          home: SharedCashScreen(
            commands: h.cash,
            repository: CashRepositoryImpl(h.db),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Hacer corte provisional'));
      await tester.tap(find.text('Hacer corte provisional'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Los demás pueden tener ventas sin enviar'),
        findsOneWidget,
      );
      await tester.enterText(find.byKey(const Key('cash_amount')), '100.00');
      await tester.ensureVisible(find.byKey(const Key('cash_save')));
      await tester.tap(find.byKey(const Key('cash_save')));
      await tester.pumpAndSettle();
      expect(find.text('Cierre provisional'), findsOneWidget);
      final state = (await h.cashStore.find(id))!.shared!;
      expect(state.proposals.length, 1);
      expect(state.finishes.keys, contains(h.context.deviceId));
      await expectLater(h.entry(), throwsStateError);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
  );
}
