import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/config/app_config_store.dart';
import 'package:pos_flutter/application/reports/reports_access_service.dart';
import 'package:pos_flutter/core/di/injection.dart';
import 'package:pos_flutter/data/local/config/app_config_file_store.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  const printing = MethodChannel('pos/bluetooth_printer');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory directory;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('reports-access-di-');
    messenger.setMockMethodCallHandler(channel, (_) async => directory.path);
    messenger.setMockMethodCallHandler(printing, (_) async => null);
  });
  tearDown(() async {
    if (getIt.isRegistered<AppDatabase>()) await getIt<AppDatabase>().close();
    await getIt.reset();
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(printing, null);
    await directory.delete(recursive: true);
  });

  for (final mode in AppMode.values) {
    test(
      'ajuste local en ${mode.name}: conserva reinicio sin eventos ni red',
      () async {
        var networkCalls = 0;
        await HttpOverrides.runZoned(
          () async {
            final config = AppConfig.initial.copyWith(mode: mode);
            await AppConfigFileStore().saveConfig(config);
            await setupDependencyInjection();
            final database = getIt<AppDatabase>();
            final before = await database
                .customSelect('SELECT COUNT(*) AS n FROM events')
                .getSingle();
            final access = getIt<ReportsAccessService>();
            expect(await access.isEnabled(), isFalse);
            await access.setPassword('contraseña local');
            final after = await database
                .customSelect('SELECT COUNT(*) AS n FROM events')
                .getSingle();
            expect(after.data, before.data);
            expect(
              (await getIt<AppConfigStore>().readConfig()).toJson(),
              config.toJson(),
            );
            final persisted = await File(
              '${directory.path}/reports_access.json',
            ).readAsString();
            expect(persisted, isNot(contains('contraseña local')));
            await restartDependencyInjection(previousConfig: config);
            final restarted = getIt<ReportsAccessService>();
            expect(restarted, isNot(same(access)));
            expect(await restarted.isEnabled(), isTrue);
            expect(await restarted.verifyPassword('contraseña local'), isTrue);
            await restarted.removePassword('contraseña local');
            expect(await restarted.isEnabled(), isFalse);
          },
          createHttpClient: (_) {
            networkCalls++;
            throw StateError('La contraseña no debe usar red');
          },
        );
        expect(networkCalls, 0);
      },
    );
  }
}
