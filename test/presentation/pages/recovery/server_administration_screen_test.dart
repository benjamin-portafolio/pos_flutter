import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/recovery/recovery_admin_client.dart';
import 'package:pos_flutter/application/recovery/server_activity_client.dart';
import 'package:pos_flutter/presentation/pages/recovery/server_administration_screen.dart';

class _Client implements RecoveryAdminClient, ServerActivityClient {
  final credentials = <String>[];
  final destinations = <String>[];
  bool fail = false;
  int actions = 0;

  void record(AppMode mode, String destination, String credential) {
    expect(mode, AppMode.serverSync);
    credentials.add(credential);
    destinations.add(destination);
    if (fail) throw const FormatException('Credencial inválida.');
  }

  @override
  Future<Map<String, Object?>> inspect({
    required AppMode mode,
    required String destination,
    required String credential,
  }) async {
    record(mode, destination, credential);
    return {
      'server_instance_id': 'server',
      'generation_id': 'generation',
      'server_mode': 'active',
      'dataset_id': 'dataset',
      'automatic_enrollment': false,
      'recovery_enabled': false,
      'eligibility': {'eligible': false, 'reasons': <String>[]},
      'requests': <Map<String, Object?>>[],
    };
  }

  @override
  Future<Map<String, Object?>> listEvents({
    required AppMode mode,
    required String destination,
    required String credential,
    Map<String, Object?>? snapshot,
    String? before,
  }) async {
    record(mode, destination, credential);
    return {'events': <Map<String, Object?>>[], 'next_before': null};
  }

  @override
  Future<void> execute({
    required AppMode mode,
    required String destination,
    required String credential,
    required Map<String, Object?> snapshot,
    required String action,
    String? requestId,
  }) async {
    record(mode, destination, credential);
    actions++;
  }

  @override
  Future<Map<String, Object?>> eventDetails({
    required AppMode mode,
    required String destination,
    required String credential,
    required Map<String, Object?> snapshot,
    required String eventId,
  }) async => throw UnimplementedError();

  @override
  void cancel() {}
}

void main() {
  final platform = TargetPlatformVariant.only(TargetPlatform.windows);
  Future<void> open(
    WidgetTester tester,
    _Client client, {
    AppMode mode = AppMode.serverSync,
  }) async {
    await tester.binding.setSurfaceSize(const Size(1200, 1200));
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(
      MaterialApp(
        home: ServerAdministrationScreen(
          client: client,
          activityClient: client,
          mode: mode,
          initialDestination: 'https://pos.example',
        ),
      ),
    );
  }

  Future<void> login(WidgetTester tester) async {
    await tester.enterText(
      find.byKey(const ValueKey('server_admin_password')),
      ' contraseña de prueba ',
    );
    await tester.tap(find.text('Acceder'));
    await tester.pumpAndSettle();
  }

  testWidgets(
    'valida al entrar y comparte acceso en las tres herramientas hasta cerrar sesión',
    (tester) async {
      final client = _Client();
      await open(tester, client);
      expect(find.text('Panel de administración'), findsNothing);
      expect(client.credentials, isEmpty);
      await login(tester);
      expect(find.text('Panel de administración'), findsOneWidget);
      expect(find.byType(TextField), findsNothing);
      for (final label in [
        'Alta de dispositivos',
        'Últimos cambios',
        'Recuperación del servidor',
        'Alta de dispositivos',
      ]) {
        await tester.tap(find.text(label));
        await tester.pumpAndSettle();
        expect(find.byType(TextField), findsNothing);
        expect(find.text('Servidor: https://pos.example'), findsWidgets);
        await tester.pageBack();
        await tester.pumpAndSettle();
      }
      expect(client.credentials, List.filled(5, ' contraseña de prueba '));
      expect(client.destinations, List.filled(5, 'https://pos.example'));
      expect(client.actions, 0);
      await tester.tap(find.text('Cerrar sesión'));
      await tester.pumpAndSettle();
      expect(find.text('Panel de administración'), findsNothing);
      expect(
        tester
            .widget<TextField>(
              find.byKey(const ValueKey('server_admin_password')),
            )
            .controller!
            .text,
        isEmpty,
      );
      // Otro destino exige un acceso nuevo y no recibe silenciosamente el secreto anterior.
      await tester.enterText(
        find.byKey(const ValueKey('server_admin_destination')),
        'https://other.example',
      );
      await login(tester);
      expect(client.destinations.last, 'https://other.example');
    },
    variant: platform,
  );

  testWidgets(
    'contraseña incorrecta conserva el acceso bloqueado y permite reintentar',
    (tester) async {
      final client = _Client()..fail = true;
      await open(tester, client);
      await login(tester);
      expect(find.text('Credencial inválida.'), findsOneWidget);
      expect(find.text('Panel de administración'), findsNothing);
      client.fail = false;
      await login(tester);
      expect(find.text('Panel de administración'), findsOneWidget);
    },
    variant: platform,
  );

  testWidgets('salir del panel exige autenticarse de nuevo', (tester) async {
    final client = _Client();
    await tester.pumpWidget(
      MaterialApp(
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
              onPressed: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => ServerAdministrationScreen(
                    client: client,
                    mode: AppMode.serverSync,
                    initialDestination: 'https://pos.example',
                  ),
                ),
              ),
              child: const Text('Abrir panel'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('Abrir panel'));
    await tester.pumpAndSettle();
    await login(tester);
    await tester.pageBack();
    await tester.pumpAndSettle();
    await tester.tap(find.text('Abrir panel'));
    await tester.pumpAndSettle();
    expect(find.text('Panel de administración'), findsNothing);
    expect(
      tester
          .widget<TextField>(
            find.byKey(const ValueKey('server_admin_password')),
          )
          .controller!
          .text,
      isEmpty,
    );
  }, variant: platform);

  testWidgets('standalone no ofrece herramientas ni hace consultas', (
    tester,
  ) async {
    final client = _Client();
    await open(tester, client, mode: AppMode.standalone);
    expect(
      find.text('Disponible en computadora y en modo servidor.'),
      findsOneWidget,
    );
    expect(find.byType(TextField), findsNothing);
    expect(client.credentials, isEmpty);
  }, variant: platform);
}
