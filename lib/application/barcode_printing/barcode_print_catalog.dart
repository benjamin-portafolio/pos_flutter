import 'barcode_print_entry.dart';

abstract interface class BarcodePrintCatalog {
  /// Includes all current active assignments, even non-generated, for collisions.
  Future<List<BarcodePrintEntry>> read();
}
