import 'package:pdf/pdf.dart';
import 'barcode_print_entry.dart';
import 'barcode_print_document.dart';

abstract interface class BarcodePrintRenderer {
  Future<BarcodePrintDocument> generate(
    List<BarcodePrintEntry> entries, {
    PdfPageFormat paper = PdfPageFormat.letter,
    int columns = 2,
  });
}
