import 'dart:io';

abstract interface class BackupFileAccess {
  Future<bool> save(File archive, {required String fileName});
  Future<File?> pick();
}
