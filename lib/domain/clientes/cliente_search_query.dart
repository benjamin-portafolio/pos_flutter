import 'package:unorm_dart/unorm_dart.dart' as unorm;

/// Comparación pura compartida por listado, selector y ranking de clientes.
/// Normaliza solo para buscar: conserva los datos y el formato originales.
class ClienteSearchQuery {
  ClienteSearchQuery(String search)
    : _name = normalizeName(search),
      _phone = _phoneDigits(search);

  final String _name;
  final String? _phone;

  static final _accents = RegExp(r'[\u0300-\u036f]');
  static final _phoneFormat = RegExp(r'^[0-9\s()+-]+$');
  static final _nonDigits = RegExp(r'[^0-9]');

  static String normalizeName(String value) =>
      unorm.nfkd(value).toLowerCase().replaceAll(_accents, '').trim();

  static String? _phoneDigits(String? value) {
    if (value == null || !_phoneFormat.hasMatch(value)) return null;
    final digits = value.replaceAll(_nonDigits, '');
    return digits.isEmpty ? null : digits;
  }

  /// Nombre parcial o fragmento contiguo de teléfono, sin convertirlo a número
  /// ni quitar prefijos. Una consulta vacía admite también teléfonos nulos.
  bool matches({required String nombre, required String? telefono}) =>
      _name.isEmpty ||
      normalizeName(nombre).contains(_name) ||
      (_phone != null && (_phoneDigits(telefono)?.contains(_phone) ?? false));
}
