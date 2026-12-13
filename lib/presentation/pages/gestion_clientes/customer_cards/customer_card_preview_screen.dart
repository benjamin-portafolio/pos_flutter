import 'package:flutter/material.dart';
import 'package:printing/printing.dart';
import 'package:pdf/pdf.dart';
import '../../../../application/barcode_printing/barcode_print_document.dart';
import '../../../../application/barcode_printing/barcode_print_output.dart';

class CustomerCardPreviewScreen extends StatefulWidget {
  const CustomerCardPreviewScreen({
    super.key,
    required this.document,
    required this.label,
    required this.output,
  });
  final BarcodePrintDocument document;
  final String label;
  final BarcodePrintOutput output;
  @override
  State<CustomerCardPreviewScreen> createState() =>
      _CustomerCardPreviewScreenState();
}

class _CustomerCardPreviewScreenState extends State<CustomerCardPreviewScreen> {
  bool busy = false;
  Future<void> _run(int action) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (action == 0) {
        await widget.output.save(widget.document);
      } else if (action == 1) {
        await Printing.sharePdf(
          bytes: widget.document.bytes,
          filename: 'tarjetas_clientes.pdf',
        );
      } else {
        if (!await widget.output.canPrint()) {
          throw StateError('Impresión del sistema no disponible.');
        }
        await widget.output.print(widget.document);
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('$e')));
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(
        widget.document.codes == 1
            ? 'Vista previa de tarjeta'
            : 'Vista previa de tarjetas',
      ),
    ),
    body: Column(
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Text(
            '${widget.label}\n${widget.document.codes} ${widget.document.codes == 1 ? 'tarjeta' : 'tarjetas'} · ${widget.document.pages} ${widget.document.pages == 1 ? 'hoja' : 'hojas'} · ${widget.document.paper == PdfPageFormat.a4 ? 'A4' : 'Carta'} · Imprimir a tamaño real / 100 %.',
          ),
        ),
        Expanded(
          child: PdfPreview(
            build: (_) async => widget.document.bytes,
            initialPageFormat: widget.document.paper,
            canChangePageFormat: false,
            canChangeOrientation: false,
            allowPrinting: false,
            allowSharing: false,
            useActions: false,
            canDebug: false,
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
                  onPressed: busy ? null : () => _run(0),
                  icon: const Icon(Icons.save_alt),
                  label: const Text('Guardar PDF'),
                ),
                OutlinedButton.icon(
                  onPressed: busy ? null : () => _run(1),
                  icon: const Icon(Icons.share),
                  label: const Text('Compartir'),
                ),
                FilledButton.icon(
                  onPressed: busy ? null : () => _run(2),
                  icon: const Icon(Icons.print),
                  label: const Text('Imprimir'),
                ),
              ],
            ),
          ),
        ),
      ],
    ),
  );
}
