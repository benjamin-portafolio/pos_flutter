import 'dart:io';

import 'package:file_picker/file_picker.dart';

import '../../../application/backup/backup_file_access.dart';

class SystemBackupFileAccess implements BackupFileAccess {
  @override
  Future<bool> save(File archive, {required String fileName}) async {
    final path = await FilePicker.saveFile(
      dialogTitle: 'Guardar respaldo',
      fileName: fileName,
      type: FileType.custom,
      allowedExtensions: ['zip'],
      bytes: await archive.readAsBytes(),
    );
    if (path == null) return false;
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      await archive.copy(path);
    }
    return true;
  }

  @override
  Future<File?> pick() async {
    final result = await FilePicker.pickFiles(
      dialogTitle: 'Seleccionar respaldo del POS',
      type: FileType.custom,
      allowedExtensions: ['zip'],
    );
    final path = result?.paths.single;
    return path == null ? null : File(path);
  }
}
