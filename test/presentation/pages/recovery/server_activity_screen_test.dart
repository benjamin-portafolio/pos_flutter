import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/recovery/server_activity_client.dart';
import 'package:pos_flutter/presentation/pages/recovery/server_activity_screen.dart';
import 'package:pos_flutter/presentation/pages/recovery/server_administration_screen.dart';

const firstId = '33333333-3333-4333-8333-333333333333';
Map<String, Object?> event(String id, String type, String sequence) => {
  'event_id': id,
  'aggregate_type': 'product',
  'aggregate_id': id,
  'event_type': type,
  'device_id': 'tablet-01',
  'user_id': 'admin',
  'server_sequence': sequence,
  'created_at_local': '2026-11-30T10:39:00Z',
  'created_at_server': '2026-11-30T10:42:00Z',
  'sync_status': 'conflict',
  'rejection_reason': 'La versión base cambió.',
};

class ActivityClient implements ServerActivityClient {
  final calls = <String?>[];
  final details = <String>[];
  bool empty = false;
  bool failOlder = false;
  bool failDetail = false;
  Completer<Map<String, Object?>>? pending;
  int cancelled = 0;
  @override
  void cancel() => cancelled++;
  @override
  Future<Map<String, Object?>> listEvents({
    required AppMode mode,
    required String destination,
    required String credential,
    Map<String, Object?>? snapshot,
    String? before,
  }) async {
    calls.add(before);
    expect(mode, AppMode.serverSync);
    expect(destination, 'https://pos.example');
    expect(credential, 'secreto');
    if (pending != null) return pending!.future;
    if (before != null && failOlder) {
      throw const FormatException('Sin conexión.');
    }
    return {
      'server_instance_id': 'server',
      'generation_id': 'generation',
      'events': empty
          ? <Map<String, Object?>>[]
          : [
              before == null
                  ? event(firstId, 'producto_actualizado', '100')
                  : event(
                      '44444444-4444-4444-8444-444444444444',
                      'venta_confirmada',
                      '99',
                    ),
            ],
      'next_before': empty || before != null ? null : '100',
    };
  }

  @override
  Future<Map<String, Object?>> eventDetails({
    required AppMode mode,
    required String destination,
    required String credential,
    required Map<String, Object?> snapshot,
    required String eventId,
  }) async {
    details.add(eventId);
    if (failDetail) throw const FormatException('Detalle no disponible.');
    return {
      'event_id': eventId,
      'payload': {'nombre': 'Café'},
      'payload_omitted': false,
    };
  }
}

void main() {
  final platform = TargetPlatformVariant.only(TargetPlatform.windows);
  Future<void> open(WidgetTester tester, ActivityClient client) async {
    await tester.binding.setSurfaceSize(const Size(1100, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: ServerActivityScreen(
          client: client,
          mode: AppMode.serverSync,
          initialDestination: 'https://pos.example',
        ),
      ),
    );
    await tester.enterText(
      find.byKey(const ValueKey('activity_password')),
      'secreto',
    );
  }

  Future<void> load(WidgetTester tester) async {
    await tester.tap(find.text('Consultar cambios'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'dashboard opens history without automatically contacting the server',
    (tester) async {
      final client = ActivityClient();
      await tester.pumpWidget(
        MaterialApp(
          home: ServerAdministrationScreen(
            activityClient: client,
            mode: AppMode.serverSync,
            initialDestination: 'https://pos.example',
          ),
        ),
      );
      await tester.tap(find.text('Últimos cambios'));
      await tester.pumpAndSettle();
      expect(find.byType(ServerActivityScreen), findsOneWidget);
      expect(client.calls, isEmpty);
      expect(client.details, isEmpty);
    },
    variant: platform,
  );

  testWidgets(
    'lists metadata, loads details on expansion and shows conflict reason',
    (tester) async {
      final client = ActivityClient();
      await open(tester, client);
      expect(client.calls, isEmpty);
      await load(tester);
      expect(find.text('Producto actualizado'), findsOneWidget);
      expect(find.textContaining('Estado: En conflicto'), findsOneWidget);
      expect(client.details, isEmpty);
      await tester.tap(find.text('Producto actualizado'));
      await tester.pumpAndSettle();
      expect(client.details, [firstId]);
      expect(find.textContaining('"nombre": "Café"'), findsOneWidget);
      expect(
        find.textContaining('Motivo: La versión base cambió.'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Realizado en el dispositivo:'),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
    variant: platform,
  );

  testWidgets(
    'retries failed pagination without losing entries, refresh starts over',
    (tester) async {
      final client = ActivityClient()..failOlder = true;
      await open(tester, client);
      await load(tester);
      await tester.tap(find.text('Ver cambios anteriores'));
      await tester.pumpAndSettle();
      expect(find.text('Sin conexión.'), findsOneWidget);
      expect(find.text('Producto actualizado'), findsOneWidget);
      client.failOlder = false;
      await tester.tap(find.text('Ver cambios anteriores'));
      await tester.pumpAndSettle();
      expect(find.text('Venta confirmada'), findsOneWidget);
      expect(find.text('Fin del historial disponible.'), findsOneWidget);
      expect(client.calls, [null, '100', '100']);
      await tester.tap(find.text('Actualizar'));
      await tester.pumpAndSettle();
      expect(client.calls.last, isNull);
      expect(find.text('Venta confirmada'), findsNothing);
      expect(find.text('Producto actualizado'), findsOneWidget);
    },
    variant: platform,
  );

  testWidgets('allows retrying a failed detail', (tester) async {
    final client = ActivityClient()..failDetail = true;
    await open(tester, client);
    await load(tester);
    await tester.tap(find.text('Producto actualizado'));
    await tester.pumpAndSettle();
    expect(find.text('Detalle no disponible.'), findsOneWidget);
    client.failDetail = false;
    await tester.ensureVisible(find.text('Reintentar detalle'));
    await tester.tap(find.text('Reintentar detalle'));
    await tester.pumpAndSettle();
    expect(find.textContaining('"nombre": "Café"'), findsOneWidget);
    expect(client.details.length, 2);
  }, variant: platform);

  testWidgets(
    'changing the credential or destination clears all loaded data',
    (tester) async {
      final client = ActivityClient();
      await open(tester, client);
      await load(tester);
      await tester.enterText(
        find.byKey(const ValueKey('activity_password')),
        'otra',
      );
      await tester.pump();
      expect(find.text('Producto actualizado'), findsNothing);
      expect(find.text('Ver cambios anteriores'), findsNothing);
      await tester.enterText(
        find.byKey(const ValueKey('activity_password')),
        'secreto',
      );
      await load(tester);
      await tester.enterText(
        find.byKey(const ValueKey('activity_destination')),
        'https://other.example',
      );
      await tester.pump();
      expect(find.text('Producto actualizado'), findsNothing);
    },
    variant: platform,
  );

  testWidgets('empty history fits a narrow screen', (tester) async {
    final client = ActivityClient()..empty = true;
    await open(tester, client);
    await tester.binding.setSurfaceSize(const Size(360, 900));
    await load(tester);
    expect(
      find.text('Todavía no hay eventos registrados en este servidor.'),
      findsOneWidget,
    );
    expect(tester.takeException(), isNull);
  }, variant: platform);

  testWidgets(
    'standalone blocks access without resolving any dependencies',
    (tester) async {
      final client = ActivityClient();
      await tester.pumpWidget(
        MaterialApp(
          home: ServerActivityScreen(client: client, mode: AppMode.standalone),
        ),
      );
      expect(
        find.text('Disponible en computadora y en modo servidor.'),
        findsOneWidget,
      );
      expect(find.byType(TextField), findsNothing);
      await tester.pumpWidget(const SizedBox());
      expect(client.calls, isEmpty);
      expect(client.cancelled, 0);
      expect(tester.takeException(), isNull);
    },
    variant: platform,
  );

  testWidgets(
    'disposal cancels a pending request and ignores its late result',
    (tester) async {
      final client = ActivityClient()
        ..pending = Completer<Map<String, Object?>>();
      await open(tester, client);
      await tester.tap(find.text('Consultar cambios'));
      await tester.pump();
      expect(find.byType(LinearProgressIndicator), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      expect(client.cancelled, 1);
      client.pending!.complete({'events': [], 'next_before': null});
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
    variant: platform,
  );
}
