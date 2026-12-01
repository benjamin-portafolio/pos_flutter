/// Persisted provenance. Legacy values are unknown, never guessed from digits.
String? normalizeBarcodeSource(String? barcode, Object? source) {
  if (source != null &&
      !['generated', 'scanned', 'manual', 'unknown'].contains(source)) {
    throw const FormatException('barcode_source inválido.');
  }
  if (barcode == null || barcode.isEmpty) {
    if (source != null) {
      throw const FormatException('Sin código, el origen debe ser null.');
    }
    return null;
  }
  return source as String? ?? 'unknown';
}

bool isReservedBarcode(String code) =>
    RegExp(r'^290[01][0-9]{28}$').hasMatch(code);
String serverBarcode(int value) =>
    '2900000000000000${value.toString().padLeft(16, '0')}';
const barcodeLimit = 9999999999999999;
