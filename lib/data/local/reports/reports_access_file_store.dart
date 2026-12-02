import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../../../application/reports/reports_access_store.dart';
import '../../../application/reports/reports_password_credential.dart';

/// Archivo independiente de AppConfig, SQLite, respaldos y paquetes de sync.
class ReportsAccessFileStore implements ReportsAccessStore {
  ReportsAccessFileStore({Future<Directory> Function()? directoryProvider})
    : _directoryProvider = directoryProvider ?? getApplicationSupportDirectory;

  final Future<Directory> Function() _directoryProvider;

  Future<File> _file() async =>
      File(p.join((await _directoryProvider()).path, 'reports_access.json'));

  @override
  Future<ReportsPasswordCredential?> read() async {
    final file = await _file();
    if (!await file.exists()) {
      if (await File('${file.path}.pending').exists()) {
        throw const FormatException('Configuración de Informes incompleta.');
      }
      return null;
    }
    // Un archivo corrupto nunca se interpreta como protección desactivada.
    final json = jsonDecode(await file.readAsString());
    if (json is! Map<String, dynamic> ||
        json['version'] != 1 ||
        !json.containsKey('credential')) {
      throw const FormatException('Configuración de Informes inválida.');
    }
    final credential = json['credential'];
    if (credential == null) return null;
    if (credential is! Map<String, dynamic>) {
      throw const FormatException('Verificador de Informes inválido.');
    }
    return ReportsPasswordCredential.fromJson(credential);
  }

  @override
  Future<void> write(ReportsPasswordCredential? credential) async {
    final file = await _file();
    await file.parent.create(recursive: true);
    final pending = File('${file.path}.pending');
    await pending.writeAsString(
      jsonEncode({'version': 1, 'credential': credential?.toJson()}),
      flush: true,
    );
    await pending.rename(file.path);
  }
}
