import '../../../device_names/device_names_builder.dart';
import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import 'package:uuid/uuid.dart';
import '../../../../core/di/injection.dart';
import '../../../../application/config/app_config_controller.dart';
import '../../../../application/commands/customer_cards/customer_card_command_service.dart';
import '../../../../application/commands/customer_cards/issue_customer_cards_command.dart';
import '../../../../application/customer_cards/customer_card_documents.dart';
import '../../../../application/customer_cards/customer_card_renderer.dart';
import '../../../../application/barcode_printing/barcode_print_document.dart';
import '../../../../application/barcode_printing/barcode_print_output.dart';
import '../../../../domain/repositories/customer_card_repository.dart';
import '../../../../domain/customer_cards/customer_card.dart';
import '../../../../domain/customer_cards/customer_card_batch.dart';
import '../../../../domain/customer_cards/customer_card_snapshot.dart';
import 'customer_card_preview_screen.dart';

class CustomerCardsScreen extends StatefulWidget {
  const CustomerCardsScreen({super.key});
  @override
  State<CustomerCardsScreen> createState() => _CustomerCardsScreenState();
}

class _CustomerCardsScreenState extends State<CustomerCardsScreen> {
  final count = TextEditingController(text: '8');
  late final Stream<List<CustomerCardBatch>> batches;
  String paper = 'letter';
  bool busy = false;
  String? intentId;
  IssueCustomerCardsCommand? attempt;
  @override
  void initState() {
    super.initState();
    batches = getIt<CustomerCardRepository>().watchBatches();
  }

  @override
  void dispose() {
    count.dispose();
    super.dispose();
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  Future<void> _show(
    List<int> bytes,
    CustomerCardSnapshot s,
    int n,
    String label,
  ) async {
    if (!mounted) return;
    final doc = BarcodePrintDocument(
      bytes: Uint8List.fromList(bytes),
      pages: (n + 7) ~/ 8,
      codes: n,
      categories: const [],
      paper: s.paper == 'a4' ? PdfPageFormat.a4 : PdfPageFormat.letter,
      columns: 2,
    );
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CustomerCardPreviewScreen(
          document: doc,
          label: label,
          output: getIt<BarcodePrintOutput>(),
        ),
      ),
    );
  }

  Future<void> _example() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final s = CustomerCardSnapshot(
        businessName: getIt<AppConfigController>().config.businessName,
        paper: paper,
      );
      final bytes = await getIt<CustomerCardRenderer>().render(s, const [
        CustomerCard(id: 'example', code: 'TC000000000000', position: 0),
      ], example: true);
      await _show(
        bytes,
        s,
        1,
        'EJEMPLO · código de muestra sin emisión ni validez',
      );
    } catch (e) {
      if (mounted) _message('$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _issue() async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (attempt == null) {
        final n = int.tryParse(count.text.trim()) ?? 0;
        if (n < 1 || n > 200) {
          throw const FormatException('Cantidad de tarjetas: 1–200.');
        }
        CustomerCardSnapshot(
          businessName: getIt<AppConfigController>().config.businessName,
          paper: paper,
        );
      }
      intentId ??= const Uuid().v4();
      attempt ??= IssueCustomerCardsCommand(
        intentId: intentId!,
        count: int.tryParse(count.text.trim()) ?? 0,
        paper: paper,
        businessName: getIt<AppConfigController>().config.businessName,
      );
      final b = await getIt<CustomerCardCommandService>().issue(attempt!);
      // The committed batch is now the durable retry target, including after restart.
      intentId = null;
      attempt = null;
      final d = await getIt<CustomerCardDocuments>().publish(
        b,
        recovery: false,
      );
      await _show(
        d.bytes,
        b.snapshot,
        b.cards.length,
        'Lote ${b.id} · documento ${d.exportId}${d.isOriginal ? ' · original' : ' · nueva exportación'}',
      );
    } catch (e) {
      if (mounted) {
        _message('$e. Si el lote aparece en el historial, recupéralo allí.');
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _open(CustomerCardBatch b, {bool recover = false}) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      if (['conflict', 'rejected'].contains(b.deliveryStatus)) {
        throw StateError('Emisión rechazada. No imprimas sus códigos.');
      }
      final docs = getIt<CustomerCardDocuments>();
      final d = recover
          ? await docs.publish(b, recovery: true)
          : await docs.open(b.id);
      if (d == null) {
        _message(
          'PDF original no disponible en este dispositivo. Usa Recuperar / nueva exportación con los mismos códigos.',
        );
        return;
      }
      await _show(
        d.bytes,
        b.snapshot,
        b.cards.length,
        'Reimpresión del lote ${b.id} · documento ${d.exportId}${d.isOriginal ? ' · original' : ' · nueva exportación; bytes distintos del original'}',
      );
    } catch (e) {
      if (mounted) _message('$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Tarjetas de clientes')),
    body: ListView(
      padding: const EdgeInsets.all(16),
      children: [
        const Text(
          'Tarjetas sin titular. Escanea una en Caja para asociarla a un cliente nuevo o existente. Los puntos se generan al confirmar compras identificadas con un programa configurado.',
        ),
        TextField(
          controller: count,
          enabled: !busy && attempt == null,
          keyboardType: TextInputType.number,
          decoration: const InputDecoration(
            labelText: 'Cantidad de tarjetas nuevas (1–200)',
          ),
        ),
        DropdownButtonFormField<String>(
          initialValue: paper,
          decoration: const InputDecoration(labelText: 'Papel'),
          items: const [
            DropdownMenuItem(value: 'letter', child: Text('Carta')),
            DropdownMenuItem(value: 'a4', child: Text('A4')),
          ],
          onChanged: busy || attempt != null
              ? null
              : (v) => setState(() => paper = v!),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 12,
          children: [
            OutlinedButton(
              onPressed: busy ? null : _example,
              child: const Text('Ver diseño de ejemplo'),
            ),
            FilledButton(
              onPressed: busy ? null : _issue,
              child: Text(
                attempt == null
                    ? 'Generar tarjetas nuevas'
                    : 'Reintentar misma intención',
              ),
            ),
          ],
        ),
        if (attempt != null)
          TextButton(
            onPressed: busy
                ? null
                : () => setState(() {
                    attempt = null;
                    intentId = null;
                  }),
            child: const Text('Descartar intento no confirmado'),
          ),
        if (busy) const LinearProgressIndicator(),
        const SizedBox(height: 24),
        Text(
          'Historial de lotes',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        StreamBuilder<List<CustomerCardBatch>>(
          stream: batches,
          builder: (context, s) {
            if (s.hasError) {
              return Text('No se pudo leer el historial: ${s.error}');
            }
            if (!s.hasData) return const LinearProgressIndicator();
            if (s.data!.isEmpty) return const Text('Todavía no hay lotes.');
            return Column(
              children: [
                for (final b in s.data!)
                  Card(
                    child: Padding(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '${b.cards.length} tarjetas · ${b.snapshot.paper == 'a4' ? 'A4' : 'Carta'} · ${DateTime.fromMillisecondsSinceEpoch(b.occurredAtMs).toLocal()}',
                          ),
                          DeviceNamesBuilder(
                            builder: (context, deviceName) => Text(
                              'Lote ${b.id}\nOrigen: ${deviceName(b.deviceId)} · Sincronización: ${b.deliveryStatus}',
                            ),
                          ),
                          FutureBuilder(
                            future: getIt<CustomerCardDocuments>().open(b.id),
                            builder: (_, d) => Text(
                              d.hasError
                                  ? 'PDF ausente/corrupto · recuperación explícita'
                                  : d.data == null
                                  ? 'PDF original no disponible localmente'
                                  : 'PDF local verificado',
                            ),
                          ),
                          Wrap(
                            spacing: 8,
                            children: [
                              TextButton(
                                onPressed: busy ? null : () => _open(b),
                                child: const Text('Abrir / reimprimir'),
                              ),
                              TextButton(
                                onPressed: busy
                                    ? null
                                    : () => _confirmRecovery(b),
                                child: const Text(
                                  'Recuperar / nueva exportación',
                                ),
                              ),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
      ],
    ),
  );
  Future<void> _confirmRecovery(CustomerCardBatch b) async {
    final ok = await showDialog<bool>(
      context: context,
      builder: (c) => AlertDialog(
        title: const Text('Recuperar PDF del lote'),
        content: const Text(
          'Se usarán los mismos códigos y diseño guardados. Si se conservan los bytes originales se restaurarán; en otro caso se creará una nueva exportación que puede tener bytes distintos. No se emitirán tarjetas nuevas.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(c, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(c, true),
            child: const Text('Recuperar'),
          ),
        ],
      ),
    );
    if (ok == true) await _open(b, recover: true);
  }
}
