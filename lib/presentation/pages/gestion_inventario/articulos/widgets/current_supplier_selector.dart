import 'package:flutter/material.dart';

import '../../../../../domain/articulos/proveedor_variante.dart';
import '../../../../../domain/proveedores/proveedor.dart';
import '../../../../../domain/repositories/proveedor_repository.dart';

/// El catálogo completo permite asociar y elegir el proveedor en un solo paso.
class CurrentSupplierSelector extends StatefulWidget {
  const CurrentSupplierSelector({
    required this.value,
    required this.relations,
    required this.onChanged,
    this.repository,
    super.key,
  });

  final String? value;
  final List<ProveedorVariante>? relations;
  final ProveedorRepository? repository;
  final ValueChanged<String?>? onChanged;

  @override
  State<CurrentSupplierSelector> createState() =>
      _CurrentSupplierSelectorState();
}

class _CurrentSupplierSelectorState extends State<CurrentSupplierSelector> {
  Stream<List<Proveedor>>? _catalog;

  @override
  void initState() {
    super.initState();
    _catalog = widget.repository?.watchProveedores();
  }

  @override
  void didUpdateWidget(CurrentSupplierSelector oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      _catalog = widget.repository?.watchProveedores();
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<List<Proveedor>>(
    stream: _catalog,
    builder: (context, snapshot) {
      final names = {
        for (final p in snapshot.data ?? <Proveedor>[]) p.id: p.nombre,
      };
      // Conservar relaciones aunque su catálogo no esté disponible.
      for (final relation in widget.relations ?? <ProveedorVariante>[]) {
        names.putIfAbsent(relation.proveedorId, () => relation.proveedorId);
      }
      if (widget.value case final id?) names.putIfAbsent(id, () => id);
      return InkWell(
        key: const Key('variant_current_supplier_field'),
        onTap: widget.onChanged == null
            ? null
            : () async {
                final selected = await showDialog<_SupplierChoice>(
                  context: context,
                  builder: (_) => _SupplierPicker(
                    names: names,
                    stream: widget.repository?.watchProveedores(),
                    initialData: snapshot.data,
                    catalogError: snapshot.hasError,
                    loading:
                        _catalog != null &&
                        !snapshot.hasData &&
                        !snapshot.hasError,
                  ),
                );
                if (selected != null && mounted) {
                  widget.onChanged?.call(selected.id);
                }
              },
        child: InputDecorator(
          decoration: InputDecoration(
            labelText: 'Proveedor actual',
            enabled: widget.onChanged != null,
            border: const OutlineInputBorder(),
            suffixIcon: const Icon(Icons.arrow_drop_down),
          ),
          child: Text(
            names[widget.value] ?? 'Sin proveedor actual',
            overflow: TextOverflow.ellipsis,
          ),
        ),
      );
    },
  );
}

class _SupplierChoice {
  const _SupplierChoice(this.id);
  final String? id;
}

class _SupplierPicker extends StatefulWidget {
  const _SupplierPicker({
    required this.names,
    required this.stream,
    required this.initialData,
    required this.catalogError,
    required this.loading,
  });

  final Map<String, String> names;
  final Stream<List<Proveedor>>? stream;
  final List<Proveedor>? initialData;
  final bool catalogError;
  final bool loading;

  @override
  State<_SupplierPicker> createState() => _SupplierPickerState();
}

class _SupplierPickerState extends State<_SupplierPicker> {
  String _query = '';

  @override
  Widget build(BuildContext context) => StreamBuilder<List<Proveedor>>(
    stream: widget.stream,
    initialData: widget.initialData,
    builder: (context, snapshot) => _buildDialog(context, snapshot),
  );

  Widget _buildDialog(
    BuildContext context,
    AsyncSnapshot<List<Proveedor>> snapshot,
  ) {
    final names = {
      ...widget.names,
      for (final p in snapshot.data ?? <Proveedor>[]) p.id: p.nombre,
    };
    final hasError =
        snapshot.hasError || (!snapshot.hasData && widget.catalogError);
    final loading = widget.loading && !snapshot.hasData && !hasError;
    final matches =
        names.entries
            .where((p) => p.value.toLowerCase().contains(_query))
            .toList()
          ..sort((a, b) => a.value.compareTo(b.value));
    return AlertDialog(
      title: const Text('Proveedor actual'),
      content: SizedBox(
        width: 420,
        height: 360,
        child: Column(
          children: [
            TextField(
              key: const Key('current_supplier_search'),
              decoration: const InputDecoration(
                labelText: 'Buscar proveedor',
                prefixIcon: Icon(Icons.search),
              ),
              onChanged: (text) =>
                  setState(() => _query = text.trim().toLowerCase()),
            ),
            Expanded(
              child: ListView(
                children: [
                  ListTile(
                    title: const Text('Sin proveedor actual'),
                    onTap: () =>
                        Navigator.pop(context, const _SupplierChoice(null)),
                  ),
                  for (final p in matches)
                    ListTile(
                      key: Key('choose_current_supplier_${p.key}'),
                      title: Text(p.value),
                      subtitle:
                          names.values.where((name) => name == p.value).length >
                              1
                          ? Text(p.key.substring(0, 8))
                          : null,
                      onTap: () =>
                          Navigator.pop(context, _SupplierChoice(p.key)),
                    ),
                  if (loading) const Center(child: CircularProgressIndicator()),
                  if (hasError)
                    const Text('No se pudo cargar el catálogo de proveedores.'),
                  if (!loading && !hasError && matches.isEmpty)
                    const Text(
                      'Sin proveedores coincidentes. Para crear uno, usa la pestaña PROVEEDORES.',
                    ),
                ],
              ),
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('CANCELAR'),
        ),
      ],
    );
  }
}
