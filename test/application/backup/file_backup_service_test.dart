import 'package:pos_flutter/application/device_names/device_names_service.dart';
import 'package:pos_flutter/data/local/device_names/file_device_names_repository.dart';
import 'package:pos_flutter/data/local/identity/device_identity_file_store.dart';
import '../../support/device_names/fixture.dart' as names_fixture;
import 'dart:convert';
import 'dart:io';

import 'package:archive/archive.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/backup/backup_file_access.dart';
import 'package:pos_flutter/application/backup/backup_manifest.dart';
import 'package:pos_flutter/application/backup/file_backup_service.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/config/app_config_controller.dart';
import 'package:pos_flutter/data/local/backup/database_restore_service.dart';
import 'package:pos_flutter/data/local/backup/database_snapshot_service.dart';
import 'package:pos_flutter/data/local/backup/database_state_reader.dart';
import 'package:pos_flutter/data/local/backup/zip_backup_file_codec.dart';
import 'package:pos_flutter/data/local/config/app_config_file_store.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

import '../../support/quotation_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp;
  late QuotationHarness harness;
  late AppConfigController config;
  late AppConfigFileStore store;
  late _Files files;
  late FileBackupService service;

  setUp(() async {
    temp = await Directory.systemTemp.createTemp('pos-file-backup-test-');
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => temp.path,
        );
    harness = QuotationHarness(
      database: AppDatabase(),
      mode: AppMode.standalone,
    );
    await harness.seed();
    await harness.add();
    config = AppConfigController(
      AppConfig.initial.copyWith(
        setupCompleted: true,
        businessName: 'Tienda archivo',
      ),
    );
    store = AppConfigFileStore(directoryProvider: () async => temp);
    await store.saveConfig(config.config);
    files = _Files(File('${temp.path}/saved.zip'));
    service = FileBackupService(
      deviceId: 'device-local',
      configController: config,
      configStore: store,
      snapshotService: DriftDatabaseSnapshotService(
        db: harness.db,
        stateReader: DriftDatabaseStateReader(db: harness.db),
      ),
      restoreService: DriftDatabaseRestoreService(db: harness.db),
      codec: ZipBackupFileCodec(),
      files: files,
    );
  });
  tearDown(() async {
    await harness.dispose();
    await config.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
    await temp.delete(recursive: true);
  });

  Future<void> rewrite({
    void Function(Map<String, dynamic>)? metadata,
    void Function(sql.Database)? database,
    String? extra,
  }) async {
    final archive = ZipDecoder().decodeBytes(await files.saved.readAsBytes());
    final json =
        jsonDecode(
              utf8.decode(
                archive.find(BackupManifest.manifestFileName)!.content,
              ),
            )
            as Map<String, dynamic>;
    if (database != null) {
      final dbFile = File('${temp.path}/edited.db');
      await dbFile.writeAsBytes(
        archive.find(BackupManifest.latestDatabaseFileName)!.content,
      );
      final db = sql.sqlite3.open(dbFile.path);
      try {
        database(db);
      } finally {
        db.close();
      }
      final bytes = await dbFile.readAsBytes();
      archive.add(
        ArchiveFile.bytes(BackupManifest.latestDatabaseFileName, bytes),
      );
      json['sha256'] = sha256.convert(bytes).toString();
    }
    metadata?.call(json);
    archive.add(
      ArchiveFile.string(BackupManifest.manifestFileName, jsonEncode(json)),
    );
    if (extra != null) archive.add(ArchiveFile.string(extra, 'unexpected'));
    await files.saved.writeAsBytes(ZipEncoder().encode(archive));
  }

  test(
    'SQLite real: guardar, modificar, restaurar y reabrir sin Google',
    () async {
      final before = await harness.contents();
      expect(await service.saveBackup(), isTrue);
      expect(await files.temporary!.exists(), isFalse);
      await harness.add();
      config.update(config.config.copyWith(businessName: 'Nombre posterior'));
      await service.restoreBackup(files.saved);
      await harness.dispose();
      harness = QuotationHarness(
        database: AppDatabase(),
        mode: AppMode.standalone,
      );
      expect(await harness.contents(), before);
      final reopened = await store.readConfig();
      expect(reopened.setupCompleted, isTrue);
      expect(reopened.businessName, 'Tienda archivo');
      expect(reopened.authProvider, 'local');
      expect(reopened.usesGoogleDriveBackup, isFalse);
      expect(await harness.db.select(harness.db.eventRefs).get(), isEmpty);
      expect(
        (await harness.db.select(harness.db.events).get()).every(
          (e) => e.deliveryStatus == 'not_required',
        ),
        isTrue,
      );
    },
  );

  test(
    'ZIP comercial conserva identidad y perfil del destino, excluye origen',
    () async {
      final identityFile = File('${temp.path}/device_identity.txt');
      await identityFile.writeAsString('source-device\n', flush: true);
      DeviceNamesService names(String id) => DeviceNamesService(
        repository: FileDeviceNamesRepository(temp),
        information: names_fixture.Information(),
        localDeviceId: id,
        isServerSync: () => false,
      );
      final source = names('source-device');
      await source.personalize('Origen');
      await service.saveBackup();
      await source.dispose();
      final archive = ZipDecoder().decodeBytes(await files.saved.readAsBytes());
      expect(archive.files.map((f) => f.name).toSet(), {
        BackupManifest.latestDatabaseFileName,
        BackupManifest.manifestFileName,
      });
      await identityFile.writeAsString('destination-device\n', flush: true);
      final destination = names('destination-device');
      await destination.personalize('Destino');
      final profileFile = File('${temp.path}/device_names.v1.json');
      final before = await profileFile.readAsBytes();
      await service.restoreBackup(files.saved);
      expect(await profileFile.readAsBytes(), before);
      expect(
        await DeviceIdentityFileStore(
          directoryProvider: () async => temp,
        ).getDeviceId(),
        'destination-device',
      );
      final own = await names('destination-device').read();
      expect(own.displayName, 'Destino');
      expect(own.state.request, isNull);
      expect(own.state.intent, isNull);
      expect(own.confirmedProfile, isNull);
      await destination.dispose();
    },
  );

  test(
    'restaurar en alta inicial conserva ajustes locales y no activa Drive',
    () async {
      await service.saveBackup();
      config.update(AppConfig.initial);
      await service.restoreBackup(
        files.saved,
        initialConfig: AppConfig.initial.copyWith(
          cashEnabled: false,
          bankEnabled: false,
        ),
      );
      final reopened = await store.readConfig();
      expect(reopened.setupCompleted, isTrue);
      expect(reopened.cashEnabled, isFalse);
      expect(reopened.bankEnabled, isFalse);
      expect(reopened.backupProvider, BackupProvider.none);
    },
  );

  test(
    'archivo no altera cuenta Drive existente y fuerza siguiente respaldo',
    () async {
      await service.saveBackup();
      config.update(
        config.config.copyWith(
          authProvider: 'google',
          backupProvider: BackupProvider.googleDrive,
          googleUserId: 'account',
          lastBackupLocalSequence: 900,
          lastBackupAt: DateTime.now(),
        ),
      );
      await service.restoreBackup(files.saved);
      expect(config.config.usesGoogleDriveBackup, isTrue);
      expect(config.config.googleUserId, 'account');
      expect(config.config.lastBackupAt, isNull);
      expect(config.config.lastBackupLocalSequence, isNull);
    },
  );

  test(
    'cancelar guardado limpia temporales y no cambia configuración',
    () async {
      final previous = config.config.toJson();
      files.cancelSave = true;
      expect(await service.saveBackup(), isFalse);
      expect(await files.temporary!.exists(), isFalse);
      expect(config.config.toJson(), previous);
    },
  );

  for (final corruption in [
    'hash',
    'version',
    'mode',
    'path',
    'pending',
    'refs',
    'binding',
    'schema',
    'zip',
  ]) {
    test('rechaza $corruption sin sustituir la base ni configuración', () async {
      await service.saveBackup();
      switch (corruption) {
        case 'hash':
          await rewrite(metadata: (m) => m['sha256'] = '0' * 64);
        case 'version':
          await rewrite(metadata: (m) => m['version'] = 99);
        case 'mode':
          await rewrite(metadata: (m) => m['mode'] = 'server_sync');
        case 'path':
          await rewrite(extra: '../escape.db');
        case 'pending':
          await rewrite(
            database: (db) =>
                db.execute("UPDATE events SET delivery_status='pending'"),
          );
        case 'refs':
          await rewrite(
            database: (db) => db.execute(
              "INSERT INTO event_refs(event_ref_id,event_id,ref_type,ref_id,relationship,source) SELECT 'ref',event_id,'sale','s','affects','local_pending' FROM events LIMIT 1",
            ),
          );
        case 'binding':
          await rewrite(
            database: (db) => db.execute(
              "UPDATE recovery_local_state SET dataset_id='remote'",
            ),
          );
        case 'schema':
          await rewrite(
            database: (db) => db.execute('CREATE TABLE unknown_extra(id TEXT)'),
          );
        case 'zip':
          await files.saved.writeAsString('not a backup');
      }
      await harness.add();
      final previous = await harness.contents();
      final previousConfig = config.config.toJson();
      await expectLater(service.restoreBackup(files.saved), throwsA(anything));
      expect(await harness.contents(), previous);
      expect(config.config.toJson(), previousConfig);
    });
  }

  test('server_sync rechaza exportación, selección y restauración', () async {
    config.update(config.config.copyWith(mode: AppMode.serverSync));
    await expectLater(service.saveBackup(), throwsStateError);
    await expectLater(service.selectBackup(), throwsStateError);
    await expectLater(service.restoreBackup(files.saved), throwsStateError);
    expect(files.temporary, isNull);
  });
}

class _Files implements BackupFileAccess {
  _Files(this.saved);
  final File saved;
  File? temporary;
  bool cancelSave = false;
  @override
  Future<File?> pick() async => saved;
  @override
  Future<bool> save(File archive, {required String fileName}) async {
    temporary = archive;
    if (cancelSave) return false;
    await archive.copy(saved.path);
    return true;
  }
}
