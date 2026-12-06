import 'dart:math' as math;

import 'package:flutter/material.dart';

import '../../../domain/categorias/color_categoria.dart';
import '../../../domain/ventas/sale_draft.dart';
import '../caja/models/sale_draft_display.dart';
import '../gestion_inventario/categorias/category_color_palette.dart';
import 'models/article_search_item.dart';

/// Mosaicos de variantes compartidos por la búsqueda y las categorías.
class ArticleVariantGrid extends StatelessWidget {
  const ArticleVariantGrid({
    required this.items,
    required this.draft,
    required this.onSelected,
    this.embedded = false,
    super.key,
  });

  final List<ArticleSearchItem> items;
  final SaleDraft? draft;
  final ValueChanged<ArticleSearchItem>? onSelected;
  final bool embedded;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final width = constraints.maxWidth - 24;
      final columns = (width / 100).floor().clamp(2, 6);
      final tileWidth = (width - (columns - 1) * 8) / columns;
      final circleSize = math.min(100.0, tileWidth * 0.64);
      final scaler = MediaQuery.textScalerOf(context);
      // Reserva dos líneas por nombre y una para el precio con texto ampliado.
      final tileHeight =
          circleSize +
          32 +
          scaler.scale(14) * 1.2 * 3 +
          scaler.scale(12) * 1.2 * 2;
      return GridView.builder(
        shrinkWrap: embedded,
        primary: embedded ? false : null,
        physics: embedded ? const NeverScrollableScrollPhysics() : null,
        padding: const EdgeInsets.fromLTRB(12, 4, 12, 12),
        keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
        gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
          crossAxisCount: columns,
          crossAxisSpacing: 8,
          mainAxisSpacing: 8,
          mainAxisExtent: tileHeight,
        ),
        itemCount: items.length,
        itemBuilder: (context, index) {
          final item = items[index];
          return _ArticleVariantTile(
            key: ValueKey(item.variant.varianteId),
            item: item,
            quantityLabel: draft == null
                ? ''
                : SaleDraftDisplay.badge(draft!, item.variant.varianteId),
            circleSize: circleSize,
            onTap: onSelected == null ? null : () => onSelected!(item),
          );
        },
      );
    },
  );
}

class _ArticleVariantTile extends StatelessWidget {
  const _ArticleVariantTile({
    required this.item,
    required this.circleSize,
    required this.quantityLabel,
    required this.onTap,
    super.key,
  });

  final ArticleSearchItem item;
  final double circleSize;
  final String quantityLabel;
  final VoidCallback? onTap;

  @override
  Widget build(BuildContext context) {
    final variantName = item.variant.nombre?.trim();
    final minor = item.variant.precioVentaMenor;
    final price =
        '\$${minor ~/ 100}.${(minor % 100).toString().padLeft(2, '0')}';
    return Semantics(
      label: [
        item.article.nombre,
        if (variantName != null && variantName.isNotEmpty) variantName,
        price,
        if (quantityLabel.isNotEmpty) 'En la venta: $quantityLabel',
      ].join(', '),
      excludeSemantics: true,
      button: true,
      enabled: onTap != null,
      onTap: onTap,
      child: Card(
        margin: EdgeInsets.zero,
        color: Colors.white,
        surfaceTintColor: Colors.white,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
        child: InkWell(
          onTap: onTap,
          borderRadius: BorderRadius.circular(4),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              children: [
                Container(
                  alignment: Alignment.center,
                  padding: const EdgeInsets.all(6),
                  foregroundDecoration: quantityLabel.isEmpty
                      ? null
                      : const BoxDecoration(
                          shape: BoxShape.circle,
                          color: Color(0x22000000),
                        ),
                  width: circleSize,
                  height: circleSize,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: CategoryColorPalette.resolve(
                      item.article.categoriaColor ?? ColorCategoria.grey,
                    ),
                  ),
                  child: quantityLabel.isEmpty
                      ? null
                      : FittedBox(
                          fit: BoxFit.scaleDown,
                          child: Text(
                            quantityLabel,
                            textAlign: TextAlign.center,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 22,
                              fontWeight: FontWeight.bold,
                              shadows: [
                                Shadow(color: Colors.black87, blurRadius: 3),
                              ],
                            ),
                          ),
                        ),
                ),
                const SizedBox(height: 8),
                Text(
                  item.article.nombre,
                  textAlign: TextAlign.center,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    fontSize: 14,
                    height: 1.2,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                if (variantName != null && variantName.isNotEmpty) ...[
                  const SizedBox(height: 4),
                  Text(
                    variantName,
                    textAlign: TextAlign.center,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      fontSize: 12,
                      height: 1.2,
                      color: Color(0xFF616161),
                    ),
                  ),
                ],
                const SizedBox(height: 4),
                FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text(
                    price,
                    textAlign: TextAlign.center,
                    maxLines: 1,
                    style: TextStyle(
                      fontSize: 14,
                      height: 1.2,
                      color: Theme.of(context).colorScheme.primary,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
