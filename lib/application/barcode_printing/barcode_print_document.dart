import 'dart:typed_data';
import 'package:pdf/pdf.dart';

/// Final frozen bytes: preview, save and print consume this same document.
class BarcodePrintDocument {
  BarcodePrintDocument({
    required Uint8List bytes,
    required this.pages,
    required this.codes,
    required List<String> categories,
    required this.paper,
    required this.columns,
  }) : _bytes = Uint8List.fromList(bytes),
       categories = List.unmodifiable(categories);
  final Uint8List _bytes;
  Uint8List get bytes => _bytes.asUnmodifiableView();
  final int pages;
  final int codes;
  final List<String> categories;
  final PdfPageFormat paper;
  final int columns;
}
