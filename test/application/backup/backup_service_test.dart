import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/backup/backup_manifest.dart';
import 'package:pos_flutter/application/backup/backup_service.dart';
import 'package:pos_flutter/application/backup/backup_store.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/config/app_config_controller.dart';
import 'package:pos_flutter/application/config/app_config_store.dart';

void main() {
  late AppConfigController controller;
  late _FakeAppConfigStore configStore;
  late _FakeBackupStore backupStore;
  late _FakeDatabaseStateReader stateReader;
  late _FakeDatabaseSnapshotService snapshotService;
  late _FakeDatabaseRestoreService restoreService;
  late BackupService service;

  setUp(() {
    final config = AppConfig.initial.copyWith(
      setupCompleted: true,
      authProvider: 'google',
      backupProvider: BackupProvider.googleDrive,
    );
    controller = AppConfigController(config);
    configStore = _FakeAppConfigStore(config);
    backupStore = _FakeBackupStore();
    stateReader = _FakeDatabaseStateReader(
      const DatabaseState(eventCount: 2, lastLocalSequence: 2),
    );
    snapshotService = _FakeDatabaseSnapshotService();
    restoreService = _FakeDatabaseRestoreService();
    service = BackupService(
      deviceId: 'device-1',
      appConfigController: controller,
      appConfigStore: configStore,
      backupStore: backupStore,
      stateReader: stateReader,
      snapshotService: snapshotService,
      restoreService: restoreService,
    );
  });

  tearDown(() async {
    await controller.dispose();
    await snapshotService.dispose();
  });

  test('PDF técnico posterior al evento exige respaldo por revisión', () async {
    controller.update(
      controller.config.copyWith(
        lastBackupLocalSequence: 2,
        lastBackupDataRevision: 10,
      ),
    );
    stateReader.state = const DatabaseState(
      eventCount: 2,
      lastLocalSequence: 2,
      dataRevision: 11,
    );
    expect((await service.backupIfChanged()).status, BackupRunStatus.completed);
    controller.update(controller.config.copyWith(lastBackupDataRevision: 11));
    expect(
      (await service.backupIfChanged()).status,
      BackupRunStatus.skippedNoChanges,
    );
  });
  test(
    'restore conserva nombre comercial del manifest sin cambiar usuario ni modo',
    () async {
      final previous = controller.config;
      stateReader.state = const DatabaseState(
        eventCount: 0,
        lastLocalSequence: 0,
      );
      backupStore.session.latestManifest = BackupManifest(
        mode: AppMode.standalone,
        googleUserId: 'google-1',
        deviceId: 'old-device',
        schemaVersion: 17,
        backupCreatedAt: DateTime.utc(2026, 12, 7),
        eventCount: 2,
        lastLocalSequence: 2,
        databaseFile: BackupManifest.latestDatabaseFileName,
        sha256: 'sha',
        businessNameSnapshot: 'Comercio restaurado',
      );
      expect((await service.restoreIfLocalDatabaseEmpty()).didRestore, isTrue);
      expect(controller.config.businessName, 'Comercio restaurado');
      expect(controller.config.userId, previous.userId);
      expect(controller.config.mode, previous.mode);
      final dirty = controller.config
          .copyWith(lastBackupDataRevision: 12)
          .copyWith(businessName: 'Otro nombre');
      expect(dirty.lastBackupDataRevision, isNull);
      final old = backupStore.session.latestManifest!.toJson()
        ..remove('businessNameSnapshot');
      expect(BackupManifest.fromJson(old).businessNameSnapshot, isNull);
    },
  );
  test('backupNow sube snapshot y persiste metadata de Google Drive', () async {
    final now = DateTime.utc(2026, 7, 9, 3);

    final result = await service.backupNow(now: now);

    expect(result.status, BackupRunStatus.completed);
    expect(backupStore.session.uploadedManifest, isNotNull);
    expect(backupStore.session.uploadedManifest!.mode, AppMode.standalone);
    expect(backupStore.session.uploadedManifest!.googleUserId, 'google-1');
    expect(backupStore.session.uploadedManifest!.deviceId, 'device-1');
    expect(backupStore.session.uploadedManifest!.eventCount, 2);
    expect(backupStore.session.uploadedManifest!.lastLocalSequence, 2);
    expect(backupStore.session.uploadedDatabaseExistsAtUpload, isTrue);

    expect(configStore.config.googleUserId, 'google-1');
    expect(configStore.config.googleUserEmail, 'user@example.com');
    expect(configStore.config.lastBackupAt, now);
    expect(configStore.config.lastBackupLocalSequence, 2);
    expect(
      backupStore.session.uploadedManifest!.businessNameSnapshot,
      controller.config.businessName,
    );
  });

  test(
    'backupIfChanged omite respaldo si no avanzo la secuencia local',
    () async {
      final config = controller.config.copyWith(lastBackupLocalSequence: 2);
      controller.update(config);
      configStore.config = config;

      final result = await service.backupIfChanged();

      expect(result.status, BackupRunStatus.skippedNoChanges);
      expect(snapshotService.createCount, 0);
      expect(backupStore.session.uploadedManifest, isNull);
    },
  );

  test(
    'restoreIfLocalDatabaseEmpty no restaura cuando hay datos locales',
    () async {
      final result = await service.restoreIfLocalDatabaseEmpty();

      expect(result.status, BackupRestoreStatus.skippedLocalDataExists);
      expect(backupStore.openSessionCount, 1);
      expect(configStore.config.googleUserId, 'google-1');
      expect(restoreService.restoreCount, 0);
    },
  );

  test(
    'setupInitialLocalDatabase restaura respaldo remoto antes de crear snapshot',
    () async {
      final manifest = BackupManifest(
        mode: AppMode.standalone,
        googleUserId: 'google-1',
        deviceId: 'device-remote',
        schemaVersion: 3,
        backupCreatedAt: DateTime.utc(2026, 7, 8, 3),
        eventCount: 5,
        lastLocalSequence: 9,
        databaseFile: BackupManifest.latestDatabaseFileName,
        sha256: 'remote-sha',
      );
      backupStore.session.latestManifest = manifest;

      final result = await service.setupInitialLocalDatabase(
        config: AppConfig.initial.copyWith(
          setupCompleted: true,
          authProvider: 'google',
          backupProvider: BackupProvider.googleDrive,
        ),
      );

      expect(result.status, InitialLocalDatabaseSetupStatus.restoredFromBackup);
      expect(result.requiresRestart, isTrue);
      expect(snapshotService.createCount, 0);
      expect(restoreService.restoreCount, 1);
      expect(restoreService.lastSha256, 'remote-sha');
      expect(backupStore.session.uploadedManifest, isNull);
      expect(configStore.config.googleUserId, 'google-1');
      expect(configStore.config.googleUserEmail, 'user@example.com');
      expect(configStore.config.lastBackupAt, manifest.backupCreatedAt);
      expect(configStore.config.lastBackupLocalSequence, 9);
    },
  );

  test(
    'setupInitialLocalDatabase crea base nueva y la respalda si Drive no tiene respaldo',
    () async {
      final now = DateTime.utc(2026, 7, 9, 4);

      final result = await service.setupInitialLocalDatabase(
        config: AppConfig.initial.copyWith(
          setupCompleted: true,
          authProvider: 'google',
          backupProvider: BackupProvider.googleDrive,
        ),
        now: now,
      );

      expect(result.status, InitialLocalDatabaseSetupStatus.createdAndBackedUp);
      expect(result.requiresRestart, isFalse);
      expect(snapshotService.createCount, 1);
      expect(restoreService.restoreCount, 0);
      expect(backupStore.session.uploadedManifest, isNotNull);
      expect(backupStore.session.uploadedManifest!.backupCreatedAt, now);
      expect(configStore.config.googleUserId, 'google-1');
      expect(configStore.config.googleUserEmail, 'user@example.com');
      expect(configStore.config.lastBackupAt, now);
      expect(configStore.config.lastBackupLocalSequence, 2);
    },
  );

  test(
    'conectar Drive desde local autoriza sin reemplazar datos existentes',
    () async {
      controller.update(
        controller.config.copyWith(
          authProvider: 'local',
          backupProvider: BackupProvider.none,
        ),
      );
      expect(
        (await service.backupNow()).status,
        BackupRunStatus.skippedDisabled,
      );
      expect(backupStore.openSessionCount, 0);
      final result = await service.restoreIfLocalDatabaseEmpty();
      expect(result.status, BackupRestoreStatus.skippedLocalDataExists);
      expect(controller.config.usesGoogleDriveBackup, isTrue);
      expect(controller.config.googleUserId, 'google-1');
      expect(restoreService.restoreCount, 0);
    },
  );

  test('cancelar autorización conserva standalone sin Google', () async {
    final local = AppConfig.initial.copyWith(setupCompleted: true);
    controller.update(local);
    backupStore.available = false;
    final result = await service.restoreIfLocalDatabaseEmpty();
    expect(result.status, BackupRestoreStatus.skippedAuthUnavailable);
    expect(controller.config, same(local));
    expect(restoreService.restoreCount, 0);
  });

  test('backupNow queda desactivado en serverSync', () async {
    final config = controller.config.copyWith(mode: AppMode.serverSync);
    controller.update(config);
    configStore.config = config;

    final result = await service.backupNow();

    expect(result.status, BackupRunStatus.skippedDisabled);
    expect(backupStore.openSessionCount, 0);
  });
}

class _FakeAppConfigStore implements AppConfigStore {
  _FakeAppConfigStore(this.config);

  AppConfig config;

  @override
  Future<AppConfig> readConfig() async => config;

  @override
  Future<void> saveConfig(AppConfig config) async {
    this.config = config;
  }
}

class _FakeBackupStore implements BackupStore {
  final session = _FakeBackupStoreSession();
  var openSessionCount = 0;
  bool available = true;

  @override
  Future<BackupStoreSession?> openSession({required bool interactive}) async {
    openSessionCount++;
    return available ? session : null;
  }
}

class _FakeBackupStoreSession implements BackupStoreSession {
  @override
  BackupAccount get account =>
      const BackupAccount(userId: 'google-1', email: 'user@example.com');

  BackupManifest? uploadedManifest;
  BackupManifest? latestManifest;
  bool uploadedDatabaseExistsAtUpload = false;

  @override
  Future<File?> downloadLatestDatabase({required Directory destination}) async {
    await destination.create(recursive: true);
    final file = File('${destination.path}/remote.db');
    await file.writeAsBytes([4, 5, 6], flush: true);
    return file;
  }

  @override
  Future<BackupManifest?> readLatestManifest() async {
    return latestManifest;
  }

  @override
  Future<void> uploadBackup({
    required File databaseFile,
    required BackupManifest manifest,
  }) async {
    uploadedDatabaseExistsAtUpload = await databaseFile.exists();
    uploadedManifest = manifest;
  }
}

class _FakeDatabaseStateReader implements DatabaseStateReader {
  _FakeDatabaseStateReader(this.state);

  DatabaseState state;

  @override
  Future<DatabaseState> readState() async => state;
}

class _FakeDatabaseSnapshotService implements DatabaseSnapshotService {
  Directory? _tempDir;
  var createCount = 0;

  @override
  Future<DatabaseSnapshot> createSnapshot() async {
    createCount++;
    _tempDir = await Directory.systemTemp.createTemp('backup_service_test_');
    final file = File('${_tempDir!.path}/snapshot.db');
    await file.writeAsBytes([1, 2, 3], flush: true);
    return DatabaseSnapshot(
      file: file,
      schemaVersion: 3,
      eventCount: 2,
      lastLocalSequence: 2,
      sha256: 'sha',
    );
  }

  Future<void> dispose() async {
    final tempDir = _tempDir;
    if (tempDir != null && await tempDir.exists()) {
      await tempDir.delete(recursive: true);
    }
  }
}

class _FakeDatabaseRestoreService implements DatabaseRestoreService {
  var restoreCount = 0;
  String? lastSha256;

  @override
  Future<void> restoreSnapshot(
    File snapshotFile, {
    required String sha256,
  }) async {
    restoreCount++;
    lastSha256 = sha256;
  }
}
