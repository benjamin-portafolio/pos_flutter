import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

/// On-demand wire evidence to diagnose a format rejected by the scale parser.
class ScaleReadingDiagnostic extends StatelessWidget {
  const ScaleReadingDiagnostic({super.key, required this.frameHex});

  final String frameHex;

  @override
  Widget build(BuildContext context) => ExpansionTile(
    title: const Text('Detalles de la lectura rechazada'),
    children: [
      const Text(
        'Comparte estos datos para revisar el formato enviado por la báscula.',
      ),
      SelectableText('Bytes (HEX): $frameHex'),
      TextButton.icon(
        onPressed: () => Clipboard.setData(ClipboardData(text: frameHex)),
        icon: const Icon(Icons.copy),
        label: const Text('Copiar lectura'),
      ),
    ],
  );
}
