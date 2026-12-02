import 'barcode_print_document.dart';

abstract interface class BarcodePrintOutput {
  Future<bool> canPrint();

  /// false is normal user cancellation.
  Future<bool> save(BarcodePrintDocument document);
  Future<bool> print(BarcodePrintDocument document);
}
