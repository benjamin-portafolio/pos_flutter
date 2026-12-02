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

/// Format 1 is immutable legacy; absent versions on receipts mean format 1.
bool isReservedBarcode(String code) =>
    RegExp(r'^(290[01][0-9]{28}|2900[0-9]{8}|29[0-9]{16})$').hasMatch(code);
const barcodeLimit = 9999999999999999;
const compactBarcodeLimit = 99999999;
const currentBarcodeFormat = 2;
int barcodeFormat(Object? value) {
  if (value == null) return 1;
  if (value is! int || (value != 1 && value != 2)) {
    throw const FormatException('Formato de código incompatible.');
  }
  return value;
}

int barcodeFormatLimit(int version) =>
    version == 2 ? compactBarcodeLimit : barcodeLimit;
int barcodeBlockSize(int version) => version == 2 ? 100 : 1000;
String serverBarcode(int value, {int formatVersion = 1}) {
  barcodeFormat(formatVersion);
  if (value < 1 || value > barcodeFormatLimit(formatVersion)) {
    throw StateError('Espacio de códigos agotado.');
  }
  return formatVersion == 2
      ? '2900${value.toString().padLeft(8, '0')}'
      : '2900000000000000${value.toString().padLeft(16, '0')}';
}

/// Preserve the original 12-digit random namespace; each segment has 9999 codes.
String standaloneCompactBarcode(String namespace, int value) {
  if (!RegExp(r'^\d{12}$').hasMatch(namespace) || value < 1 || value > 9999) {
    throw const FormatException('Emisión local incompatible.');
  }
  return '29$namespace${value.toString().padLeft(4, '0')}';
}
