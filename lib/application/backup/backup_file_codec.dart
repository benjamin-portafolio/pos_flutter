import 'dart:io';

import 'backup_manifest.dart';
import 'backup_service.dart';

abstract interface class BackupFileCodec {
  Future<File> encode(DatabaseSnapshot snapshot, BackupManifest manifest);

  /// Extrae solo a staging privado y valida el paquete antes de restaurar.
  Future<BackupManifest> decode(File archive, Directory staging);
}
