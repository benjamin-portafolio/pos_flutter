import 'reports_password_credential.dart';

abstract interface class ReportsAccessStore {
  /// Ausente significa protección desactivada; errores de lectura se propagan.
  Future<ReportsPasswordCredential?> read();

  Future<void> write(ReportsPasswordCredential? credential);
}
