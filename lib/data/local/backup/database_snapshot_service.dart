import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:path/path.dart' as p;
import 'package:sqlite3/sqlite3.dart';

import '../../../application/backup/backup_manifest.dart';
import '../../../application/backup/backup_service.dart';
import '../drift/app_database.dart';

class DriftDatabaseSnapshotService implements DatabaseSnapshotService {
  DriftDatabaseSnapshotService({
    required AppDatabase db,
    required DatabaseStateReader stateReader,
  }) : _db = db;

  final AppDatabase _db;

  @override
  Future<DatabaseSnapshot> createSnapshot() async {
    final tempDir = await Directory.systemTemp.createTemp('pos_backup_');
    final snapshotFile = File(
      p.join(tempDir.path, BackupManifest.latestDatabaseFileName),
    );

    await _db.customStatement('VACUUM INTO ?', [snapshotFile.path]);
    _validateIntegrity(snapshotFile);

    // Read the cut, not a potentially newer live state after VACUUM.
    final raw = sqlite3.open(snapshotFile.path, mode: OpenMode.readOnly);
    late final DatabaseState state;
    try {
      final row = raw
          .select(
            'SELECT COUNT(*) event_count,COALESCE(MAX(local_sequence),0) last_local_sequence,(SELECT data_revision FROM recovery_local_state WHERE singleton=1) data_revision FROM events',
          )
          .single;
      state = DatabaseState(
        eventCount: row['event_count'] as int,
        lastLocalSequence: row['last_local_sequence'] as int,
        dataRevision: row['data_revision'] as int,
      );
    } finally {
      raw.close();
    }
    return DatabaseSnapshot(
      file: snapshotFile,
      schemaVersion: _db.schemaVersion,
      dataRevision: state.dataRevision,
      eventCount: state.eventCount,
      lastLocalSequence: state.lastLocalSequence,
      sha256: await _sha256(snapshotFile),
    );
  }
}

void _validateIntegrity(File databaseFile) {
  final sqlite = sqlite3.open(databaseFile.path);
  try {
    final result = sqlite.select('PRAGMA integrity_check');
    final value = result.isEmpty ? null : result.first.values.first;
    if (value != 'ok') {
      throw StateError('El snapshot SQLite no paso integrity_check.');
    }
  } finally {
    sqlite.close();
  }
}

Future<String> _sha256(File file) async {
  final digest = await sha256.bind(file.openRead()).first;
  return digest.toString();
}
