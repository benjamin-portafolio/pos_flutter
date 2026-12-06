import 'package:flutter/material.dart';
import '../../../../core/di/injection.dart';
import '../../../../application/commands/proveedores/save_supplier_order_layout_command.dart';
import '../../../../application/commands/proveedores/supplier_order_layout_command_service.dart';
import '../../../../application/sync/projections/supplier_order_layout_projection.dart';
import '../../../../application/sync/projections/supplier_order_layout_store.dart';
import '../../../../domain/proveedores/replenishment_candidate.dart';
import '../../../../domain/repositories/supplier_order_repository.dart';

/// Orden predeterminado por proveedor; cada flecha guarda un cambio independiente.
class SupplierOrderLayoutScreen extends StatefulWidget {
  const SupplierOrderLayoutScreen({
    required this.supplierId,
    required this.supplierName,
    super.key,
  });
  final String supplierId, supplierName;
  @override
  State<SupplierOrderLayoutScreen> createState() =>
      _SupplierOrderLayoutScreenState();
}

class _SupplierOrderLayoutScreenState extends State<SupplierOrderLayoutScreen> {
  late final layouts = getIt<SupplierOrderLayoutStore>().watch(
    widget.supplierId,
  );
  late final candidates = getIt<SupplierOrderRepository>().watchCandidates();
  bool busy = false;
  Future<void> _move(
    SupplierOrderLayoutProjection? layout,
    List<ReplenishmentCandidate> rows,
    int index,
    int direction,
  ) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final ids = [...?layout?.variantIds];
      for (final c in rows) {
        if (!ids.contains(c.variantId)) ids.add(c.variantId);
      }
      final a = ids.indexOf(rows[index].variantId),
          b = ids.indexOf(rows[index + direction].variantId);
      final first = ids[a];
      ids[a] = ids[b];
      ids[b] = first;
      await getIt<SupplierOrderLayoutCommandService>().save(
        SaveSupplierOrderLayoutCommand(
          supplierId: widget.supplierId,
          base: layout,
          variantIds: ids,
        ),
      );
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
    appBar: AppBar(title: const Text('Orden predeterminado')),
    body: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.all(16),
          child: Text(
            '${widget.supplierName}\nUsa las flechas para ordenar las variantes de los próximos pedidos. Los pedidos guardados conservan su orden.',
          ),
        ),
        Expanded(
          child: StreamBuilder<SupplierOrderLayoutProjection?>(
            stream: layouts,
            builder: (context, layoutSnapshot) {
              if (layoutSnapshot.hasError) {
                return const Center(child: Text('No se pudo cargar el orden.'));
              }
              if (layoutSnapshot.connectionState == ConnectionState.waiting) {
                return const Center(child: CircularProgressIndicator());
              }
              return StreamBuilder<List<ReplenishmentCandidate>>(
                stream: candidates,
                builder: (context, snapshot) {
                  if (snapshot.hasError) {
                    return const Center(
                      child: Text('No se pudieron cargar las variantes.'),
                    );
                  }
                  if (!snapshot.hasData) {
                    return const Center(child: CircularProgressIndicator());
                  }
                  final available = snapshot.data!
                      .where((c) => c.supplierId == widget.supplierId)
                      .toList();
                  final layout = layoutSnapshot.data;
                  final rows =
                      layout?.order(available, (c) => c.variantId) ?? available;
                  if (rows.isEmpty) {
                    return const Center(
                      child: Text(
                        'No hay variantes disponibles para este proveedor.',
                      ),
                    );
                  }
                  return ListView.builder(
                    itemCount: rows.length,
                    itemBuilder: (context, index) {
                      final c = rows[index];
                      return Card(
                        key: ValueKey('layout_${c.variantId}'),
                        child: ListTile(
                          title: Text(c.productName),
                          subtitle: c.variantName == null
                              ? null
                              : Text(c.variantName!),
                          trailing: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              IconButton(
                                key: ValueKey('layout_down_${c.variantId}'),
                                tooltip: 'Bajar variante',
                                icon: const Icon(
                                  Icons.arrow_drop_down,
                                  size: 32,
                                ),
                                onPressed: busy || index == rows.length - 1
                                    ? null
                                    : () => _move(layout, rows, index, 1),
                              ),
                              IconButton(
                                key: ValueKey('layout_up_${c.variantId}'),
                                tooltip: 'Subir variante',
                                icon: const Icon(Icons.arrow_drop_up, size: 32),
                                onPressed: busy || index == 0
                                    ? null
                                    : () => _move(layout, rows, index, -1),
                              ),
                            ],
                          ),
                        ),
                      );
                    },
                  );
                },
              );
            },
          ),
        ),
      ],
    ),
  );
}
