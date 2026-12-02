import 'reports_access_store.dart';
import 'reports_password_hasher.dart';

/// Ajuste de esta instalación, sin comandos de negocio ni sincronización.
class ReportsAccessService {
  ReportsAccessService({
    required ReportsAccessStore store,
    ReportsPasswordHasher? hasher,
  }) : _store = store,
       _hasher = hasher ?? ReportsPasswordHasher();

  final ReportsAccessStore _store;
  final ReportsPasswordHasher _hasher;
  bool _saving = false;

  Future<bool> isEnabled() async => await _store.read() != null;

  Future<bool> verifyPassword(String password) async {
    final credential = await _store.read();
    return credential == null || await _hasher.verify(password, credential);
  }

  Future<void> setPassword(String password, {String? currentPassword}) =>
      _save(password, currentPassword);

  Future<void> removePassword(String currentPassword) =>
      _save(null, currentPassword);

  Future<void> _save(String? password, String? currentPassword) async {
    if (_saving) throw StateError('Ya se está guardando la contraseña.');
    if (password != null && password.trim().isEmpty) {
      throw ArgumentError('Escribe una contraseña.');
    }
    _saving = true;
    try {
      final current = await _store.read();
      if (current != null &&
          (currentPassword == null ||
              !await _hasher.verify(currentPassword, current))) {
        throw ArgumentError('La contraseña actual es incorrecta.');
      }
      // Los espacios forman parte de la contraseña, no se normaliza el secreto.
      await _store.write(
        password == null ? null : await _hasher.create(password),
      );
    } finally {
      _saving = false;
    }
  }
}
