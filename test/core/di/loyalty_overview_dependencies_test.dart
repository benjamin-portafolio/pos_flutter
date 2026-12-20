import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/config/app_config_controller.dart';
import 'package:pos_flutter/core/di/injection.dart';
import 'package:pos_flutter/application/printing/printer_gateway.dart';
import 'package:pos_flutter/data/local/config/app_config_file_store.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/repositories/loyalty_overview_repository_impl.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_overview_query.dart';
import 'package:pos_flutter/domain/repositories/loyalty_overview_repository.dart';

import '../../support/fake_printer_gateway.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory directory;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('pos_overview_s3_di_');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => directory.path,
        );
  });
  tearDown(() async {
    if (getIt.isRegistered<AppDatabase>()) {
      await getIt<AppDatabase>().close();
    }
    if (getIt.isRegistered<AppConfigController>()) {
      await getIt<AppConfigController>().dispose();
    }
    await getIt.reset(dispose: false);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    await directory.delete(recursive: true);
  });
  for (final mode in AppMode.values) {
    test(
      'DI real: lector usa base/modo vigentes sin inicializar red ${mode.name}',
      () async {
        var attempts = 0;
        await HttpOverrides.runZoned(
          () async {
            final config = AppConfig.initial.copyWith(
              mode: mode,
              setupCompleted: true,
              backupProvider: BackupProvider.none,
            );
            await AppConfigFileStore().saveConfig(config);
            await setupDependencyInjection();
            final reader =
                getIt<LoyaltyOverviewRepository>()
                    as LoyaltyOverviewRepositoryImpl;
            expect(reader.db, same(getIt<AppDatabase>()));
            expect(reader.mode, mode);
            final db = reader.db;
            await db.customStatement('PRAGMA query_only=ON');
            final overview = await reader
                .watchOverview(LoyaltyOverviewQuery())
                .first;
            expect(overview.context.serverSync, mode == AppMode.serverSync);
            expect(overview.metrics.registeredCustomers, 0);
            await db.customStatement('PRAGMA query_only=OFF');
            // Un nuevo runtime recrea DI; no retiene el lector/base anterior.
            final other = mode == AppMode.standalone
                ? AppMode.serverSync
                : AppMode.standalone;
            await AppConfigFileStore().saveConfig(
              config.copyWith(mode: other, setupCompleted: false),
            );
            await getIt.unregister<PrinterGateway>();
            getIt.registerSingleton<PrinterGateway>(FakePrinterGateway());
            await restartDependencyInjection(
              previousConfig: config.copyWith(setupCompleted: false),
            );
            final next =
                getIt<LoyaltyOverviewRepository>()
                    as LoyaltyOverviewRepositoryImpl;
            expect(next.db, isNot(same(db)));
            expect(next.mode, other);
            expect(
              (await next.watchOverview(LoyaltyOverviewQuery()).first)
                  .context
                  .serverSync,
              other == AppMode.serverSync,
            );
          },
          createHttpClient: (_) {
            attempts++;
            throw StateError('El registro/lector no debe iniciar HTTP');
          },
        );
        expect(attempts, 0);
      },
    );
  }
}
