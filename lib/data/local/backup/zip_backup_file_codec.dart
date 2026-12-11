import 'dart:convert';
import 'dart:io';

import 'package:archive/archive_io.dart';
import 'package:crypto/crypto.dart';
import 'package:sqlite3/sqlite3.dart';

import '../../../application/backup/backup_file_codec.dart';
import '../../../application/backup/backup_manifest.dart';
import '../../../application/backup/backup_service.dart';

class ZipBackupFileCodec implements BackupFileCodec {
  static const _format = 'pos-standalone-backup';

  @override
  Future<File> encode(
    DatabaseSnapshot snapshot,
    BackupManifest manifest,
  ) async {
    _validateStandalone(snapshot.file, manifest);
    final archive = File('${snapshot.file.parent.path}/respaldo.zip');
    final encoder = ZipFileEncoder()..create(archive.path);
    try {
      await encoder.addFile(
        snapshot.file,
        BackupManifest.latestDatabaseFileName,
      );
      encoder.addArchiveFile(
        ArchiveFile.string(
          BackupManifest.manifestFileName,
          jsonEncode({'format': _format, 'version': 1, ...manifest.toJson()}),
        ),
      );
    } finally {
      await encoder.close();
    }
    return archive;
  }

  @override
  Future<BackupManifest> decode(File archive, Directory staging) async {
    final input = InputFileStream(archive.path);
    try {
      final decoder = ZipDecoder();
      final contents = decoder.decodeStream(input);
      const names = {
        BackupManifest.latestDatabaseFileName,
        BackupManifest.manifestFileName,
      };
      // Rechaza entradas duplicadas, rutas, enlaces y archivos adicionales.
      if (decoder.directory.fileHeaders.length != 2 ||
          contents.length != 2 ||
          contents.any(
            (entry) =>
                !entry.isFile ||
                entry.isSymbolicLink ||
                !names.contains(entry.name),
          )) {
        throw const FormatException('El archivo no es un respaldo del POS.');
      }
      final metadata = contents.find(BackupManifest.manifestFileName)!;
      if (metadata.size > 65536) {
        throw const FormatException(
          'Los metadatos del respaldo son inválidos.',
        );
      }
      final json = jsonDecode(utf8.decode(metadata.content));
      if (json is! Map<String, dynamic> ||
          json['format'] != _format ||
          json['version'] != 1 ||
          json['mode'] != 'standalone' ||
          json['databaseFile'] != BackupManifest.latestDatabaseFileName) {
        throw const FormatException('Formato de respaldo no compatible.');
      }
      final manifest = BackupManifest.fromJson(json);
      if (manifest.schemaVersion <= 0 ||
          manifest.eventCount < 0 ||
          manifest.lastLocalSequence < 0 ||
          !RegExp(r'^[a-f0-9]{64}$').hasMatch(manifest.sha256)) {
        throw const FormatException(
          'Los metadatos del respaldo son inválidos.',
        );
      }
      final database = File(
        '${staging.path}/${BackupManifest.latestDatabaseFileName}',
      );
      final output = OutputFileStream(database.path);
      try {
        contents
            .find(BackupManifest.latestDatabaseFileName)!
            .writeContent(output);
      } finally {
        await output.close();
      }
      if ((await sha256.bind(database.openRead()).first).toString() !=
          manifest.sha256) {
        throw const FormatException(
          'El respaldo está dañado: no coincide su SHA-256.',
        );
      }
      _validateStandalone(database, manifest);
      return manifest;
    } finally {
      await input.close();
    }
  }

  void _validateStandalone(File file, BackupManifest manifest) {
    final db = sqlite3.open(file.path, mode: OpenMode.readOnly);
    try {
      if (db.select('PRAGMA integrity_check').single.values.single != 'ok' ||
          db.select('PRAGMA user_version').single.values.single !=
              manifest.schemaVersion) {
        throw const FormatException('La base del respaldo no es válida.');
      }
      final cut = db
          .select(
            'SELECT COUNT(*) AS count, COALESCE(MAX(local_sequence),0) AS sequence FROM events',
          )
          .single;
      final remote = db.select(
        "SELECT 1 FROM events WHERE delivery_status != 'not_required' LIMIT 1",
      );
      final refs = db.select('SELECT 1 FROM event_refs LIMIT 1');
      final hasRecovery = db
          .select(
            "SELECT 1 FROM sqlite_master WHERE type='table' AND name='recovery_local_state'",
          )
          .isNotEmpty;
      final bound =
          hasRecovery &&
          db
              .select(
                'SELECT 1 FROM recovery_local_state WHERE dataset_id IS NOT NULL OR server_instance_id IS NOT NULL OR generation_id IS NOT NULL LIMIT 1',
              )
              .isNotEmpty;
      if (cut['count'] != manifest.eventCount ||
          cut['sequence'] != manifest.lastLocalSequence ||
          remote.isNotEmpty ||
          refs.isNotEmpty ||
          bound) {
        throw const FormatException(
          'El respaldo no corresponde a una base standalone compatible.',
        );
      }
    } finally {
      db.close();
    }
  }
}
