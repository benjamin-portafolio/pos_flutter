import 'package:unorm_dart/unorm_dart.dart' as unorm;
import '../articulos/codigo_barras.dart';

/// A scan can identify a product or a loyalty card; product validation stays numeric.
class CustomerCardCode {
  /// Nuevas emisiones: TC + 12 dígitos; lectura compatible con los 24 anteriores.
  static const digits = 12;
  static bool isCard(String value) =>
      RegExp(r'^TC(?:[0-9]{12}|[0-9]{24})$').hasMatch(value);
  static String? scan(String? input) {
    final normalized = unorm.nfkc(input ?? '').trim().toUpperCase();
    if (isCard(normalized)) return normalized;
    return CodigoBarras.fromInput(input).value;
  }

  static bool isCardPrefix(String value) =>
      RegExp(r'^T(?:C[0-9]*)?$', caseSensitive: false).hasMatch(value.trim());
}
