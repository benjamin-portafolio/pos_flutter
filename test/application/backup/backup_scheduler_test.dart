import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/backup/backup_scheduler.dart';
import 'package:pos_flutter/application/backup/backup_service.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/config/app_config_controller.dart';

void main() {
  test(
    'detener espera respaldo activo antes de permitir sustituir SQLite',
    () async {
      final config = AppConfigController(
        AppConfig.initial.copyWith(backupProvider: BackupProvider.googleDrive),
      );
      addTearDown(config.dispose);
      final service = _Backup();
      final scheduler = BackupScheduler(
        appConfigController: config,
        backupService: service,
      );
      final run = scheduler.runDueBackup(now: DateTime(2026, 12, 10, 12));
      expect(service.calls, 1);
      var drained = false;
      final stop = scheduler.stopAndDrain().then((_) => drained = true);
      await Future<void>.delayed(Duration.zero);
      expect(drained, isFalse);
      expect(
        await scheduler.runDueBackup(now: DateTime(2026, 12, 10, 12)),
        isNull,
      );
      service.pending.complete(
        const BackupRunResult(status: BackupRunStatus.completed),
      );
      await run;
      await stop;
      expect(drained, isTrue);
    },
  );
}

class _Backup implements BackupService {
  final pending = Completer<BackupRunResult>();
  int calls = 0;
  @override
  Future<BackupRunResult> backupIfChanged({
    bool interactiveAuth = false,
    DateTime? now,
  }) {
    calls++;
    return pending.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
