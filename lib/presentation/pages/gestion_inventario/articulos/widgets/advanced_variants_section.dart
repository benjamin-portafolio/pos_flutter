import 'package:flutter/material.dart';

import '../../../../../domain/articulos/costo_estandar.dart';
import '../../../../../domain/articulos/precio_venta.dart';
import '../models/articulo_form_result.dart';

class AdvancedVariantsSection extends StatelessWidget {
  const AdvancedVariantsSection({
    required this.variants,
    this.highlightedVariantId,
    this.highlightedVariantKey,
    this.preview = false,
    this.allowAdd = true,
    required this.enabled,
    required this.error,
    required this.onEdit,
    required this.onMoveUp,
    required this.onMoveDown,
    required this.onAdd,
    super.key,
  });

  final List<ArticuloFormVarianteResult> variants;
  final String? highlightedVariantId;
  final GlobalKey? highlightedVariantKey;
  final bool preview;
  final bool allowAdd;
  final bool enabled;
  final String? error;
  final ValueChanged<int> onEdit;
  final ValueChanged<int> onMoveUp;
  final ValueChanged<int> onMoveDown;
  final VoidCallback onAdd;

  @override
  Widget build(BuildContext context) {
    final errorColor = Theme.of(context).colorScheme.error;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        for (var index = 0; index < variants.length; index++) ...[
          KeyedSubtree(
            key:
                highlightedVariantId != null &&
                    variants[index].id == highlightedVariantId
                ? highlightedVariantKey
                : null,
            child: _VariantDraftCard(
              key: Key('article_variant_card_$index'),
              variant: variants[index],
              highlighted:
                  highlightedVariantId != null &&
                  variants[index].id == highlightedVariantId,
              preview: preview,
              enabled: enabled,
              onTap: () => onEdit(index),
              onMoveUp: enabled && !preview && index > 0
                  ? () => onMoveUp(index)
                  : null,
              onMoveDown: enabled && !preview && index < variants.length - 1
                  ? () => onMoveDown(index)
                  : null,
            ),
          ),
          const SizedBox(height: 10),
        ],
        OutlinedButton.icon(
          key: const Key('add_article_variant_button'),
          onPressed: enabled && !preview && allowAdd ? onAdd : null,
          icon: const Icon(Icons.add),
          label: const Text('Agregar variante'),
        ),
        if (error != null) ...[
          const SizedBox(height: 8),
          Text(
            error!,
            key: const Key('article_variants_error'),
            style: Theme.of(
              context,
            ).textTheme.bodySmall?.copyWith(color: errorColor),
          ),
        ],
      ],
    );
  }
}

class _VariantDraftCard extends StatelessWidget {
  const _VariantDraftCard({
    required this.variant,
    required this.highlighted,
    required this.preview,
    required this.enabled,
    required this.onTap,
    required this.onMoveUp,
    required this.onMoveDown,
    super.key,
  });

  final ArticuloFormVarianteResult variant;
  final bool highlighted;
  final bool preview;
  final bool enabled;
  final VoidCallback onTap;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    final cost = _parsedCost(variant.costoEstandar);
    final hasCost = cost != null;
    final hasBarcode = variant.codigoBarras?.trim().isNotEmpty ?? false;
    final hasSupplier =
        (variant.proveedores?.isNotEmpty ?? false) ||
        (variant.currentSupplier.establecer
                ? variant.currentSupplier.valor
                : variant.currentSupplierId) !=
            null;
    return Card(
      margin: EdgeInsets.zero,
      color: highlighted ? colorScheme.secondaryContainer : null,
      child: InkWell(
        onTap: enabled ? onTap : null,
        borderRadius: BorderRadius.circular(4),
        child: Padding(
          padding: const EdgeInsets.all(16),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              if (highlighted)
                const Text(
                  'Variante escaneada',
                  key: Key('article_scanned_variant'),
                ),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(
                    child: Text(
                      variant.nombre ?? 'Variante sin nombre',
                      style: Theme.of(context).textTheme.titleMedium,
                    ),
                  ),
                  _VariantIndicator(
                    icon: Icons.payments_outlined,
                    iconKey: const Key('variant_standard_cost_icon'),
                    active: hasCost,
                    label: hasCost
                        ? 'Costo estándar registrado'
                        : 'Sin costo estándar',
                  ),
                  const SizedBox(width: 8),
                  _VariantIndicator(
                    icon: Icons.barcode_reader,
                    iconKey: const Key('variant_barcode_icon'),
                    active: hasBarcode,
                    label: hasBarcode
                        ? 'Código de barras registrado'
                        : 'Sin código de barras',
                  ),
                  const SizedBox(width: 8),
                  _VariantIndicator(
                    icon: Icons.local_shipping_outlined,
                    iconKey: const Key('variant_supplier_icon'),
                    active: hasSupplier,
                    label: hasSupplier
                        ? 'Proveedor asociado'
                        : 'Sin proveedor asociado',
                  ),
                  const SizedBox(width: 8),
                  _VariantIndicator(
                    icon: Icons.inventory_2_outlined,
                    iconKey: const Key('variant_inventory_tracking_icon'),
                    active: variant.seguimientoExistencias,
                    label: variant.seguimientoExistencias
                        ? 'Seguimiento de existencias activado'
                        : 'Sin seguimiento de existencias',
                  ),
                ],
              ),
              const SizedBox(height: 12),
              Wrap(
                spacing: 24,
                runSpacing: 12,
                children: [
                  _VariantMetric(
                    label: 'Precio de venta',
                    value: _formatDraftPrice(variant.precioVenta),
                  ),
                  _VariantMetric(
                    label: 'Costo estándar (opcional)',
                    value: cost == null ? '—' : _formatMoney(cost),
                  ),
                  _VariantMetric(
                    label: preview
                        ? 'Seguimiento de existencias'
                        : 'Existencia inicial',
                    value: variant.seguimientoExistencias
                        ? (preview
                              ? 'Activado'
                              : variant.existenciaInicial ?? '0')
                        : 'Sin seguimiento',
                  ),
                ],
              ),
              const SizedBox(height: 4),
              Align(
                alignment: Alignment.centerRight,
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      key: const Key('move_article_variant_down_button'),
                      onPressed: onMoveDown,
                      color: colorScheme.primary,
                      disabledColor: colorScheme.primary.withValues(
                        alpha: 0.35,
                      ),
                      tooltip: 'Bajar variante',
                      icon: const Icon(Icons.arrow_drop_down, size: 32),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      key: const Key('move_article_variant_up_button'),
                      onPressed: onMoveUp,
                      color: colorScheme.primary,
                      disabledColor: colorScheme.primary.withValues(
                        alpha: 0.35,
                      ),
                      tooltip: 'Subir variante',
                      icon: const Icon(Icons.arrow_drop_up, size: 32),
                    ),
                  ],
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  static int? _parsedCost(String? input) {
    try {
      return CostoEstandar.fromInput(input)?.unidadMenor;
    } on ArgumentError {
      return null;
    }
  }

  static String _formatDraftPrice(String input) {
    try {
      return _formatMoney(PrecioVenta.fromInput(input).unidadMenor);
    } on ArgumentError {
      return '—';
    }
  }

  static String _formatMoney(int minor) {
    final whole = minor ~/ 100;
    final cents = (minor % 100).toString().padLeft(2, '0');
    return '\$$whole.$cents';
  }
}

class _VariantMetric extends StatelessWidget {
  const _VariantMetric({required this.label, required this.value});

  final String label;
  final String value;

  @override
  Widget build(BuildContext context) {
    return ConstrainedBox(
      constraints: const BoxConstraints(minWidth: 132, maxWidth: 210),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label, style: Theme.of(context).textTheme.bodySmall),
          const SizedBox(height: 2),
          Text(value),
        ],
      ),
    );
  }
}

class _VariantIndicator extends StatelessWidget {
  const _VariantIndicator({
    required this.icon,
    required this.iconKey,
    required this.active,
    required this.label,
  });

  final IconData icon;
  final Key iconKey;
  final bool active;
  final String label;

  @override
  Widget build(BuildContext context) => Tooltip(
    message: label,
    child: Semantics(
      label: label,
      child: Icon(
        icon,
        key: iconKey,
        color: active ? Theme.of(context).colorScheme.primary : Colors.grey,
      ),
    ),
  );
}
