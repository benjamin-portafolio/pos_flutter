import 'package:flutter/material.dart';
import 'package:pdf/pdf.dart';
import '../../../../application/barcode_printing/barcode_print_catalog.dart';
import '../../../../application/barcode_printing/barcode_print_filter.dart';
import '../../../../application/barcode_printing/barcode_print_output.dart';
import '../../../../application/barcode_printing/barcode_print_renderer.dart';
import '../../../../application/barcode_printing/barcode_print_selection.dart';
import 'barcode_print_preview_screen.dart';

class BarcodePrintScreen extends StatefulWidget {
  const BarcodePrintScreen({
    super.key,
    required this.catalog,
    required this.renderer,
    required this.output,
    this.now,
  });
  final BarcodePrintCatalog catalog;
  final BarcodePrintRenderer renderer;
  final BarcodePrintOutput output;
  final DateTime Function()? now;
  @override
  State<BarcodePrintScreen> createState() => _BarcodePrintScreenState();
}

class _BarcodePrintScreenState extends State<BarcodePrintScreen> {
  BarcodePrintSelection? model;
  BarcodePrintDate date = BarcodePrintDate.all;
  DateTimeRange? range;
  Set<String?>? categories;
  String query = '';
  PdfPageFormat paper = PdfPageFormat.letter;
  int columns = 2;
  bool busy = false, failed = false;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    setState(() => failed = false);
    try {
      final rows = await widget.catalog.read();
      if (mounted) {
        setState(() => model = BarcodePrintSelection(rows, now: widget.now));
      }
    } catch (_) {
      if (mounted) setState(() => failed = true);
    }
  }

  BarcodePrintFilter get _currentFilter => BarcodePrintFilter(
    date: date,
    start: range?.start,
    end: range?.end,
    categories: categories,
    query: query,
  );
  void _filter() => setState(() => model!.apply(_currentFilter));
  Future<void> _date(BarcodePrintDate? value) async {
    if (value == null) return;
    if (value == BarcodePrintDate.range) {
      final now = (widget.now ?? DateTime.now)().toLocal();
      final picked = await showDateRangePicker(
        context: context,
        firstDate: DateTime(1970),
        lastDate: DateTime(now.year + 1, 12, 31),
        initialDateRange: range,
      );
      if (!mounted || picked == null) return;
      range = picked;
    }
    date = value;
    _filter();
  }

  Future<void> _preview() async {
    if (busy || model!.selection.isEmpty) return;
    setState(() => busy = true);
    try {
      final wanted = model!.selection;
      final current = BarcodePrintSelection(
        await widget.catalog.read(),
        now: widget.now,
      );
      current.apply(_currentFilter);
      final byId = {for (final e in current.results) e.variantId: e};
      if (wanted.any((e) {
        final fresh = byId[e.variantId];
        return fresh == null ||
            !fresh.accredited ||
            current.ambiguous.containsKey(e.code) ||
            fresh.code != e.code ||
            fresh.name != e.name ||
            fresh.categoryId != e.categoryId ||
            fresh.category != e.category ||
            fresh.generatedAtMs != e.generatedAtMs;
      })) {
        if (!mounted) return;
        model = current;
        _filter();
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'El catálogo cambió. Revisa la selección y vuelve a generar.',
            ),
          ),
        );
        return;
      }
      final document = await widget.renderer.generate(
        wanted,
        paper: paper,
        columns: columns,
      );
      if (!mounted) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => BarcodePrintPreviewScreen(
            document: document,
            output: widget.output,
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              e is FormatException
                  ? e.message
                  : 'No se pudo generar el PDF. Inténtalo de nuevo.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final m = model;
    return Scaffold(
      appBar: AppBar(title: const Text('Imprimir códigos de barras')),
      body: failed
          ? Center(
              child: FilledButton(
                onPressed: _load,
                child: const Text('No se pudo cargar. Reintentar'),
              ),
            )
          : m == null
          ? const Center(child: CircularProgressIndicator())
          : Column(
              children: [
                Flexible(
                  flex: 0,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      maxHeight: MediaQuery.sizeOf(context).height * .48,
                    ),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(12),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          TextField(
                            enabled: !busy,
                            decoration: const InputDecoration(
                              labelText: 'Buscar artículo, variante o código',
                              prefixIcon: Icon(Icons.search),
                            ),
                            onChanged: (s) {
                              query = s;
                              _filter();
                            },
                          ),
                          Wrap(
                            spacing: 16,
                            runSpacing: 8,
                            crossAxisAlignment: WrapCrossAlignment.center,
                            children: [
                              DropdownButton<BarcodePrintDate>(
                                value: date,
                                onChanged: busy ? null : _date,
                                items: const [
                                  DropdownMenuItem(
                                    value: BarcodePrintDate.all,
                                    child: Text('Todas las fechas'),
                                  ),
                                  DropdownMenuItem(
                                    value: BarcodePrintDate.today,
                                    child: Text('Hoy'),
                                  ),
                                  DropdownMenuItem(
                                    value: BarcodePrintDate.range,
                                    child: Text('Rango de fechas'),
                                  ),
                                ],
                              ),
                              if (date == BarcodePrintDate.range)
                                TextButton(
                                  onPressed: busy
                                      ? null
                                      : () => _date(BarcodePrintDate.range),
                                  child: Text(
                                    '${_day(range!.start)} - ${_day(range!.end)} (inclusivo)',
                                  ),
                                ),
                              DropdownButton<PdfPageFormat>(
                                value: paper,
                                onChanged: busy
                                    ? null
                                    : (v) => setState(() => paper = v!),
                                items: const [
                                  DropdownMenuItem(
                                    value: PdfPageFormat.letter,
                                    child: Text('Carta'),
                                  ),
                                  DropdownMenuItem(
                                    value: PdfPageFormat.a4,
                                    child: Text('A4'),
                                  ),
                                ],
                              ),
                              DropdownButton<int>(
                                value: columns,
                                onChanged: busy
                                    ? null
                                    : (v) => setState(() => columns = v!),
                                items: [
                                  for (final n in [2, 3, 4])
                                    DropdownMenuItem(
                                      value: n,
                                      child: Text('$n columnas'),
                                    ),
                                ],
                              ),
                            ],
                          ),
                          Wrap(
                            spacing: 8,
                            children: [
                              FilterChip(
                                label: const Text('Todas las categorías'),
                                selected: categories == null,
                                onSelected: busy
                                    ? null
                                    : (_) {
                                        categories = null;
                                        _filter();
                                      },
                              ),
                              for (final c in _categories(m).entries)
                                FilterChip(
                                  label: Text(c.value),
                                  selected:
                                      categories?.contains(c.key) ?? false,
                                  onSelected: busy
                                      ? null
                                      : (s) {
                                          categories = {...?categories};
                                          s
                                              ? categories!.add(c.key)
                                              : categories!.remove(c.key);
                                          _filter();
                                        },
                                ),
                            ],
                          ),
                          const Text(
                            'Al cambiar filtros se seleccionan todos los resultados. Las fechas desconocidas solo aparecen en Todas las fechas.',
                          ),
                          if (m.ambiguous.isNotEmpty)
                            ExpansionTile(
                              title: Text(
                                '${m.ambiguous.length} códigos ambiguos excluidos. Revisar registros',
                              ),
                              children: [
                                for (final a in m.ambiguous.entries)
                                  ListTile(
                                    title: Text(a.key),
                                    subtitle: Text(
                                      a.value
                                          .map(
                                            (e) =>
                                                '${e.name} · ${e.category} · ${e.variantId}',
                                          )
                                          .join('\n'),
                                    ),
                                  ),
                              ],
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 12),
                  child: Wrap(
                    spacing: 12,
                    crossAxisAlignment: WrapCrossAlignment.center,
                    children: [
                      Text(
                        '${m.selection.length} seleccionados de ${m.results.length} códigos / variantes',
                      ),
                      TextButton(
                        onPressed: busy ? null : () => setState(m.selectAll),
                        child: const Text('Seleccionar todos'),
                      ),
                      TextButton(
                        onPressed: busy ? null : () => setState(m.clear),
                        child: const Text('Desmarcar todos'),
                      ),
                    ],
                  ),
                ),
                Expanded(
                  child: m.results.isEmpty
                      ? const Center(
                          child: Text(
                            'No hay códigos generados con estos filtros.',
                          ),
                        )
                      : ListView.builder(
                          itemCount: m.results.length,
                          itemBuilder: (_, i) {
                            final e = m.results[i];
                            return CheckboxListTile(
                              value: m.selected.contains(e.variantId),
                              onChanged: busy
                                  ? null
                                  : (v) => setState(() {
                                      v == true
                                          ? m.selected.add(e.variantId)
                                          : m.selected.remove(e.variantId);
                                    }),
                              title: Text(e.name),
                              subtitle: Text(
                                '${e.code}\n${e.category}${e.generatedAtMs == null ? ' · Fecha desconocida' : ''}',
                              ),
                            );
                          },
                        ),
                ),
                SafeArea(
                  top: false,
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: FilledButton.icon(
                      onPressed: busy || m.selection.isEmpty ? null : _preview,
                      icon: busy
                          ? const SizedBox.square(
                              dimension: 18,
                              child: CircularProgressIndicator(),
                            )
                          : const Icon(Icons.preview),
                      label: const Text('Vista previa del PDF'),
                    ),
                  ),
                ),
              ],
            ),
    );
  }

  static String _day(DateTime d) => '${d.day}/${d.month}/${d.year}';
  static Map<String?, String> _categories(BarcodePrintSelection m) {
    final entries = {
      for (final e in m.entries)
        if (e.accredited) e.categoryId: e.category,
    }.entries.toList()..sort((a, b) => a.value.compareTo(b.value));
    return {for (final e in entries) e.key: e.value, null: 'Sin categoría'};
  }
}
