import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/backup/backup_file_access.dart';
import 'package:pos_flutter/application/backup/file_backup_service.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/config/app_config_controller.dart';
import 'package:pos_flutter/application/device_names/device_names_service.dart';
import 'package:pos_flutter/data/local/backup/database_restore_service.dart';
import 'package:pos_flutter/data/local/backup/database_snapshot_service.dart';
import 'package:pos_flutter/data/local/backup/database_state_reader.dart';
import 'package:pos_flutter/data/local/backup/zip_backup_file_codec.dart';
import 'package:pos_flutter/data/local/config/app_config_file_store.dart';
import 'package:pos_flutter/data/local/device_names/file_device_names_repository.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/identity/device_identity_file_store.dart';
import '../support/device_names/fixture.dart' as f;
import '../support/quotation_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final fixture = Platform.environment['POS_DEVICE_NAMES_S5_FIXTURE'];
  test(
    'S5 standalone ZIP restore in another Documents/Support destination, no network',
    () async {
      final j = jsonDecode(await File(fixture!).readAsString()) as Map;
      final root = j['runtime'] as String;
      final source = Directory('$root/standalone-source/Documents')
        ..createSync(recursive: true);
      final dest = Directory('$root/standalone-destination/Documents')
        ..createSync(recursive: true);
      final support = Directory(
        '$root/standalone-destination/Application Support',
      )..createSync(recursive: true);
      var current = source;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => current.path,
          );
      var harness = QuotationHarness(
        database: AppDatabase(),
        mode: AppMode.standalone,
      );
      final config = AppConfigController(
        AppConfig.initial.copyWith(setupCompleted: true),
      );
      final file = File('$root/standalone-commercial.zip');
      var httpCreations = 0;
      try {
        await HttpOverrides.runZoned(
          () async {
            await harness.seed();
            await harness.add();
            final expected = await harness.contents();
            FileBackupService backup() => FileBackupService(
              deviceId: 's5-standalone-source',
              configController: config,
              configStore: AppConfigFileStore(
                directoryProvider: () async => support,
              ),
              snapshotService: DriftDatabaseSnapshotService(
                db: harness.db,
                stateReader: DriftDatabaseStateReader(db: harness.db),
              ),
              restoreService: DriftDatabaseRestoreService(db: harness.db),
              codec: ZipBackupFileCodec(),
              files: _Files(file),
            );
            expect(await backup().saveBackup(), true);
            await harness.dispose();
            current = dest;
            final identity = DeviceIdentityFileStore(
              directoryProvider: () async => support,
            );
            final id = await identity.getDeviceId();
            final names = DeviceNamesService(
              repository: FileDeviceNamesRepository(support),
              information: f.Information(),
              localDeviceId: id,
              isServerSync: () => false,
            );
            await names.personalize('Destino independiente');
            final before = await File(
              '${support.path}/device_names.v1.json',
            ).readAsBytes();
            harness = QuotationHarness(
              database: AppDatabase(),
              mode: AppMode.standalone,
            );
            await harness.seed();
            await backup().restoreBackup(file);
            await harness.dispose();
            harness = QuotationHarness(
              database: AppDatabase(),
              mode: AppMode.standalone,
            );
            expect(await harness.contents(), expected);
            expect(await identity.getDeviceId(), id);
            expect(
              await File('${support.path}/device_names.v1.json').readAsBytes(),
              before,
            );
            final own = await names.read();
            expect(own.displayName, 'Destino independiente');
            expect(own.confirmedProfile, isNull);
            expect(own.state.request, isNull);
            expect(own.state.intent, isNull);
            final events = await harness.db.select(harness.db.events).get();
            expect(events, isNotEmpty);
            expect(
              events.every((e) => e.deliveryStatus == 'not_required'),
              true,
            );
            expect(
              await harness.db.select(harness.db.eventRefs).get(),
              isEmpty,
            );
            await names.dispose();
            await File(
              '${j['evidence']}/standalone-restore.json',
            ).writeAsString(
              jsonEncode({
                'source_documents': source.path,
                'destination_documents': dest.path,
                'destination_support': support.path,
                'identity_preserved': true,
                'profile_bytes_preserved': true,
                'events_not_required': events.length,
                'event_refs': 0,
                'http_client_creations': httpCreations,
                'physical_reinstallation': false,
              }),
            );
          },
          createHttpClient: (context) {
            httpCreations++;
            throw StateError('Standalone S5 forbids HTTP/WS');
          },
        );
        expect(httpCreations, 0);
      } finally {
        await harness.dispose();
        await config.dispose();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              null,
            );
      }
    },
    skip: fixture == null ? 'Opt-in: isolated S5 directory required.' : false,
  );
}

class _Files implements BackupFileAccess {
  _Files(this.file);
  final File file;
  @override
  Future<File?> pick() async => file;
  @override
  Future<bool> save(File archive, {required String fileName}) async {
    await archive.copy(file.path);
    return true;
  }
}
