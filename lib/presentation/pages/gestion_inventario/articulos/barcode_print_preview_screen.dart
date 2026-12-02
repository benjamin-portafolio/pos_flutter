import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import '../../../../application/barcode_printing/barcode_print_document.dart';
import '../../../../application/barcode_printing/barcode_print_output.dart';
import 'package:pdf/pdf.dart';

class BarcodePrintPreviewScreen extends StatefulWidget {
  const BarcodePrintPreviewScreen({
    super.key,
    required this.document,
    required this.output,
  });
  final BarcodePrintDocument document;
  final BarcodePrintOutput output;
  @override
  State<BarcodePrintPreviewScreen> createState() =>
      _BarcodePrintPreviewScreenState();
}

class _BarcodePrintPreviewScreenState extends State<BarcodePrintPreviewScreen> {
  bool busy = false, canPrint = false;
  @override
  void initState() {
    super.initState();
    _support();
  }

  Future<void> _support() async {
    try {
      final supported = await widget.output.canPrint();
      if (mounted) setState(() => canPrint = supported);
    } catch (_) {
      if (mounted) {
        _message(
          'No se pudo consultar el servicio de impresión. Puedes guardar el PDF.',
        );
      }
    }
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  Future<void> _run(bool printing) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final done = await (printing
          ? widget.output.print(widget.document)
          : widget.output.save(widget.document));
      if (mounted && done && !printing) _message('PDF guardado.');
    } catch (_) {
      if (mounted) {
        _message(
          printing
              ? 'No se pudo imprimir el PDF. Inténtalo de nuevo.'
              : 'No se pudo guardar el PDF. Inténtalo de nuevo.',
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final d = widget.document;
    return Scaffold(
      appBar: AppBar(title: const Text('Vista previa de códigos')),
      body: Column(
        children: [
          Padding(
            padding: const EdgeInsets.all(12),
            child: Text(
              '${d.codes} códigos / variantes · ${d.pages} páginas · ${d.paper == PdfPageFormat.letter ? 'Carta' : 'A4'} · ${d.columns} columnas\nCategorías: ${d.categories.join(', ')}\nImprimir a tamaño real / 100 %.',
            ),
          ),
          Expanded(
            child: PdfPreview(
              build: (_) async => d.bytes,
              initialPageFormat: d.paper,
              canChangePageFormat: false,
              canChangeOrientation: false,
              allowPrinting: false,
              allowSharing: false,
              useActions: false,
              canDebug: false,
              onError: (_, error) => const Center(
                child: Text('No se pudo mostrar la vista previa del PDF.'),
              ),
            ),
          ),
          SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.all(12),
              child: Wrap(
                spacing: 12,
                children: [
                  OutlinedButton.icon(
                    onPressed: busy ? null : () => _run(false),
                    icon: const Icon(Icons.save_alt),
                    label: const Text('Guardar PDF'),
                  ),
                  FilledButton.icon(
                    onPressed: busy || !canPrint ? null : () => _run(true),
                    icon: const Icon(Icons.print),
                    label: const Text('Imprimir'),
                  ),
                  if (busy)
                    const SizedBox.square(
                      dimension: 24,
                      child: CircularProgressIndicator(),
                    ),
                  if (!canPrint)
                    const Text('Impresión del sistema no disponible.'),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}
