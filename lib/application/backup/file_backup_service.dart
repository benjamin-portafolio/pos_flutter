import 'dart:io';

import '../config/app_config.dart';
import '../config/app_config_controller.dart';
import '../config/app_config_store.dart';
import 'backup_file_access.dart';
import 'backup_file_codec.dart';
import 'backup_manifest.dart';
import 'backup_service.dart';

class FileBackupService {
  FileBackupService({
    required this.deviceId,
    required this.configController,
    required this.configStore,
    required this.snapshotService,
    required this.restoreService,
    required this.codec,
    required this.files,
  });

  final String deviceId;
  final AppConfigController configController;
  final AppConfigStore configStore;
  final DatabaseSnapshotService snapshotService;
  final DatabaseRestoreService restoreService;
  final BackupFileCodec codec;
  final BackupFileAccess files;

  void _requireStandalone(AppConfig config) {
    if (!config.isStandalone) {
      throw StateError('Los respaldos desde archivo requieren modo local.');
    }
  }

  Future<bool> saveBackup() async {
    final config = configController.config;
    _requireStandalone(config);
    final snapshot = await snapshotService.createSnapshot();
    try {
      final now = DateTime.now().toUtc();
      final manifest = BackupManifest(
        mode: AppMode.standalone,
        googleUserId: '',
        deviceId: deviceId,
        schemaVersion: snapshot.schemaVersion,
        backupCreatedAt: now,
        eventCount: snapshot.eventCount,
        lastLocalSequence: snapshot.lastLocalSequence,
        databaseFile: BackupManifest.latestDatabaseFileName,
        sha256: snapshot.sha256,
        businessNameSnapshot: config.businessName,
      );
      final archive = await codec.encode(snapshot, manifest);
      return await files.save(
        archive,
        fileName:
            'pos_respaldo_${now.toIso8601String().replaceAll(':', '-')}.zip',
      );
    } finally {
      await snapshot.file.parent.delete(recursive: true);
    }
  }

  Future<File?> selectBackup() async {
    _requireStandalone(configController.config);
    return files.pick();
  }

  /// El llamador detiene servicios y bloquea navegación hasta reabrir la app.
  /// Conserva identidad/ajustes de la instalación; el archivo no activa Drive.
  Future<void> restoreBackup(File archive, {AppConfig? initialConfig}) async {
    _requireStandalone(configController.config);
    final config = initialConfig ?? configController.config;
    _requireStandalone(config);
    final staging = await Directory.systemTemp.createTemp('pos-file-restore-');
    try {
      final manifest = await codec.decode(archive, staging);
      await restoreService.restoreSnapshot(
        File('${staging.path}/${BackupManifest.latestDatabaseFileName}'),
        sha256: manifest.sha256,
      );
      final restored = config.copyWith(
        setupCompleted: true,
        businessName: manifest.businessNameSnapshot,
        // El archivo puede ser anterior al último respaldo remoto. Fuerza
        // una nueva copia a Drive si la instalación lo tiene habilitado.
        lastBackupAt: null,
        lastBackupLocalSequence: null,
        lastBackupDataRevision: null,
      );
      await configStore.saveConfig(restored);
      configController.update(restored);
    } finally {
      await staging.delete(recursive: true);
    }
  }
}
