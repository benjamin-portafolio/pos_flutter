import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/backup/file_backup_service.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/config/app_config_controller.dart';
import 'package:pos_flutter/core/di/injection.dart';
import 'package:pos_flutter/presentation/app/app_restart_scope.dart';
import 'package:pos_flutter/presentation/pages/backup/file_backup_actions.dart';

void main() {
  late _Service service;
  late AppConfigController controller;
  var restarts = 0;
  setUp(() async {
    await getIt.reset();
    service = _Service();
    controller = AppConfigController(
      AppConfig.initial.copyWith(setupCompleted: true),
    );
    getIt.registerSingleton<FileBackupService>(service);
    getIt.registerSingleton<AppConfigController>(controller);
    restarts = 0;
  });
  tearDown(() async {
    await controller.dispose();
    await getIt.reset();
  });
  Future<void> show(WidgetTester tester, {AppConfig? initial}) async {
    await tester.pumpWidget(
      AppRestartScope(
        initialConfig: controller.config,
        restartDependencies: (config) async {
          restarts++;
          return DependencyBootstrap(appConfig: config);
        },
        builder: (_) => MaterialApp(
          home: Scaffold(body: FileBackupActions(initialConfig: initial)),
        ),
      ),
    );
  }

  testWidgets(
    'guardar notifica solo después de guardar; cancelar no anuncia éxito',
    (tester) async {
      await show(tester);
      service.saved = false;
      await tester.tap(find.text('Guardar respaldo'));
      await tester.pumpAndSettle();
      expect(find.text('Respaldo guardado.'), findsNothing);
      service.saved = true;
      await tester.tap(find.text('Guardar respaldo'));
      await tester.pumpAndSettle();
      expect(find.text('Respaldo guardado.'), findsOneWidget);
      expect(service.saves, 2);
    },
  );

  testWidgets('cancelar selector o confirmación no restaura ni reinicia', (
    tester,
  ) async {
    await show(tester);
    service.selected = null;
    await tester.tap(find.text('Restaurar desde archivo'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('¿Restaurar respaldo?'), findsNothing);
    service.selected = File('/test/respaldo.zip');
    await tester.tap(find.text('Restaurar desde archivo'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    expect(find.text('¿Restaurar respaldo?'), findsOneWidget);
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(service.restores, 0);
    expect(restarts, 0);
  });

  testWidgets(
    'confirmar restaura y reinicia; alta inicial pasa ajustes locales',
    (tester) async {
      final initial = AppConfig.initial.copyWith(cashEnabled: false);
      await show(tester, initial: initial);
      expect(find.text('Guardar respaldo'), findsNothing);
      await tester.tap(find.text('Restaurar desde archivo'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      await tester.tap(find.text('Restaurar'));
      await tester.pumpAndSettle();
      expect(service.restores, 1);
      expect(service.initial, same(initial));
      expect(restarts, 1);
    },
  );

  testWidgets('archivo rechazado muestra error y permite reintentar', (
    tester,
  ) async {
    service.failure = const FormatException('El respaldo está dañado.');
    await show(tester);
    await tester.tap(find.text('Restaurar desde archivo'));
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 300));
    await tester.tap(find.text('Restaurar'));
    await tester.pumpAndSettle();
    expect(find.textContaining('El respaldo está dañado.'), findsOneWidget);
    expect(restarts, 0);
    expect(
      tester.widget<OutlinedButton>(find.byType(OutlinedButton)).onPressed,
      isNotNull,
    );
  });
}

class _Service implements FileBackupService {
  File? selected = File('/test/respaldo.zip');
  bool saved = true;
  int saves = 0, restores = 0;
  Object? failure;
  AppConfig? initial;
  @override
  Future<File?> selectBackup() async => selected;
  @override
  Future<bool> saveBackup() async {
    saves++;
    return saved;
  }

  @override
  Future<void> restoreBackup(File file, {AppConfig? initialConfig}) async {
    restores++;
    initial = initialConfig;
    if (failure != null) throw failure!;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
