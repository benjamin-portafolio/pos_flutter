import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:share_plus/share_plus.dart';
import 'package:pos_flutter/application/sync/models/sync_availability_snapshot.dart';
import 'package:pos_flutter/application/sync/models/sync_local_status.dart';
import 'package:pos_flutter/application/sync/models/sync_problem.dart';
import 'package:pos_flutter/application/sync/models/sync_queue_entry.dart';
import 'package:pos_flutter/application/sync/sync_activity.dart';
import 'package:pos_flutter/application/sync/sync_availability_monitor.dart';
import 'package:pos_flutter/application/sync/sync_status_controller.dart';
import 'package:pos_flutter/application/sync/sync_status_store.dart';
import 'package:pos_flutter/presentation/pages/pantalla_principal/sync_status_screen.dart';
import '../../../support/sync_queue_order_fixture.dart';

void main() {
  late _Store store;
  late SyncActivity activity;
  late _Monitor monitor;
  late SyncStatusController controller;

  setUp(() {
    store = _Store();
    activity = SyncActivity();
    monitor = _Monitor(activity);
    controller = SyncStatusController(
      store: store,
      activity: activity,
      monitor: monitor,
    );
  });
  tearDown(() async {
    controller.dispose();
    activity.dispose();
    await store.values.close();
  });

  testWidgets(
    'pedido cancelado se reconoce sin expandir ni mostrar el tipo inglés',
    (tester) async {
      tester.view.physicalSize = const Size(320, 800);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(home: SyncStatusScreen(controller: controller)),
      );
      store.values.add(
        SyncLocalStatus(
          pending: 1,
          problems: [],
          entries: [
            SyncQueueOrderFixture.entry(
              context: SyncQueueOrderFixture.document(),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('Cancelar pedido a «Distribuidora del Norte»'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Pedido ${SyncQueueOrderFixture.orderId}'),
        findsOneWidget,
      );
      expect(find.textContaining('Agua (1 litro)'), findsOneWidget);
      expect(find.textContaining(r'$30.00 MXN'), findsOneWidget);
      expect(find.textContaining('supplier_order_cancelled'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'consulta offline muestra dependencias, contenido e incidencias y se actualiza',
    (tester) async {
      await tester.pumpWidget(
        MaterialApp(home: SyncStatusScreen(controller: controller)),
      );
      final pending = _entry(
        'edit',
        payload: '{"dato":"original"}',
        waiting: ['base'],
      );
      final conflict = _entry(
        'conflict',
        status: 'conflict',
        reason: 'Versión obsoleta',
      );
      store.values.add(
        SyncLocalStatus(
          pending: 1,
          entries: [pending, conflict],
          problems: const [
            SyncProblem(
              eventId: 'conflict',
              eventType: 'test_event',
              reason: 'Versión obsoleta',
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(monitor.checks, 0);
      expect(find.text('Servidor no disponible'), findsOneWidget);
      await tester.ensureVisible(find.textContaining('Espera otros cambios'));
      await tester.tap(find.text('Cambio de registro'));
      await tester.pumpAndSettle();
      expect(find.text('base'), findsOneWidget);
      await tester.ensureVisible(find.text('Contenido del evento'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Contenido del evento'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Contenido del evento'));
      await tester.pumpAndSettle();
      expect(find.textContaining('"original"'), findsOneWidget);
      await tester.ensureVisible(find.text('Requieren atención'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Requieren atención'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.textContaining('En conflicto'));
      await tester.tap(find.text('Cambio de registro'));
      await tester.pumpAndSettle();
      expect(find.text('Versión obsoleta'), findsOneWidget);
      store.values.add(
        const SyncLocalStatus(pending: 0, problems: [], entries: []),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('No hay eventos que requieran atención.'),
        findsOneWidget,
      );
      expect(monitor.checks, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'diagnóstico exporta metadatos y dependencias sin contenido de negocio',
    (tester) async {
      Map<String, Object?>? exported;
      await tester.pumpWidget(
        MaterialApp(
          home: SyncStatusScreen(
            controller: controller,
            shareDiagnostic: (params) async {
              expect(params.fileNameOverrides, [
                'diagnostico-sincronizacion.json',
              ]);
              final raw = await params.files!.single.readAsString();
              expect(raw, isNot(contains('dato-privado')));
              expect(raw, isNot(contains(SyncQueueOrderFixture.supplierName)));
              expect(raw, isNot(contains('Entrega del lunes')));
              exported = jsonDecode(raw) as Map<String, Object?>;
              return const ShareResult('', ShareResultStatus.success);
            },
          ),
        ),
      );
      store.values.add(
        SyncLocalStatus(
          pending: 2,
          problems: [],
          entries: [
            _entry(
              'event',
              payload: '{"secret":"dato-privado"}',
              waiting: ['base'],
            ),
            SyncQueueOrderFixture.entry(
              context: SyncQueueOrderFixture.document(),
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Exportar diagnóstico'));
      await tester.pumpAndSettle();
      expect(exported!['is_backup'], false);
      expect(exported!['pending'], 2);
      expect(
        ((exported!['events'] as List).first as Map)['waiting_for_event_ids'],
        ['base'],
      );
      expect(monitor.checks, 0);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('320 px, sincronización exclusiva y recuperación informativa', (
    tester,
  ) async {
    tester.view.physicalSize = const Size(320, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final release = Completer<void>();
    monitor.release = release.future;
    await tester.pumpWidget(
      MaterialApp(home: SyncStatusScreen(controller: controller)),
    );
    store.values.add(const SyncLocalStatus(pending: 0, problems: []));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Sincronizar ahora'));
    await tester.pump();
    expect(find.widgetWithText(FilledButton, 'Sincronizando…'), findsOneWidget);
    expect(
      tester.widget<FilledButton>(find.byType(FilledButton)).onPressed,
      isNull,
    );
    release.complete();
    await tester.pumpAndSettle();
    expect(monitor.checks, 1);
    await tester.ensureVisible(find.text('Recuperación'));
    await tester.tap(find.text('Recuperación'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('no contiene los datos necesarios para restaurar'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox());
  });
}

SyncQueueEntry _entry(
  String id, {
  String payload = '{}',
  List<String> waiting = const [],
  String status = 'pending',
  String? reason,
}) => SyncQueueEntry(
  eventId: id,
  eventType: 'test_event',
  aggregateType: 'test',
  aggregateId: id,
  createdAtLocal: DateTime(2026, 12, 7),
  localSequence: 1,
  deliveryStatus: status,
  applicationStatus: 'applied',
  payloadJson: payload,
  waitingForEventIds: waiting,
  reason: reason,
);

class _Store implements SyncStatusStore {
  final values = StreamController<SyncLocalStatus>.broadcast();
  @override
  Stream<SyncLocalStatus> watch() => values.stream;
}

class _Monitor implements SyncAvailabilityMonitor {
  _Monitor(this.activity);
  final SyncActivity activity;
  int checks = 0;
  Future<void>? release;
  @override
  SyncAvailabilitySnapshot get snapshot => const SyncAvailabilitySnapshot(
    status: SyncAvailabilityStatus.unavailable,
  );
  @override
  Stream<SyncAvailabilitySnapshot> get snapshots => const Stream.empty();
  @override
  Future<void> checkNow() async {
    checks++;
    await activity.run(() async {
      await release;
    }, verifies: true);
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
