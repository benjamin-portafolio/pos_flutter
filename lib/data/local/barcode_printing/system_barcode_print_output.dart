import 'dart:io';
import 'package:file_picker/file_picker.dart';
import 'package:printing/printing.dart';
import '../../../application/barcode_printing/barcode_print_document.dart';
import '../../../application/barcode_printing/barcode_print_output.dart';

class SystemBarcodePrintOutput implements BarcodePrintOutput {
  @override
  Future<bool> canPrint() async => (await Printing.info()).canPrint;
  @override
  Future<bool> print(BarcodePrintDocument document) => Printing.layoutPdf(
    onLayout: (_) async => document.bytes,
    format: document.paper,
    name: 'Codigos de barras',
    dynamicLayout: false,
    usePrinterSettings: false,
  );
  @override
  Future<bool> save(BarcodePrintDocument document) async {
    final path = await FilePicker.saveFile(
      dialogTitle: 'Guardar códigos de barras',
      fileName: 'codigos_barras.pdf',
      type: FileType.custom,
      allowedExtensions: ['pdf'],
      bytes: document.bytes,
    );
    if (path == null) return false;
    // Mobile pickers write bytes themselves, desktop pickers only return a path.
    if (Platform.isWindows || Platform.isLinux || Platform.isMacOS) {
      await File(path).writeAsBytes(document.bytes, flush: true);
    }
    return true;
  }
}
