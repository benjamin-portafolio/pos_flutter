import 'package:flutter/material.dart';

import '../../../application/commands/ventas/agregar_producto_borrador_command.dart';
import '../../../application/commands/ventas/venta_borrador_command_service.dart';
import '../../../domain/repositories/sale_draft_repository.dart';
import '../caja/weighing/sale_measured_quantity_dialog.dart';
import 'models/article_search_item.dart';
import 'sale_quantity_form_result.dart';

/// Captura la cantidad y agrega a la misma revisión de venta que se preparó.
/// Devuelve false si se cancela o se abandona la pantalla antes de guardar.
Future<bool> addArticleToSale({
  required BuildContext context,
  required ArticleSearchItem item,
  required VentaBorradorCommandService commands,
  required SaleDraftRepository drafts,
}) async {
  final capture = await commands.prepararCaptura(item.variant.varianteId);
  if (!context.mounted) return false;
  SaleQuantityFormResult? amount;
  if (item.article.unidadVenta != null) {
    amount = await showDialog<SaleQuantityFormResult>(
      context: context,
      builder: (_) => SaleMeasuredQuantityDialog(
        allowWeighing: true,
        loadConditions: () async => capture.measured,
        watchDraft: drafts.watchCurrentDraft,
      ),
    );
    if (amount == null || !context.mounted) return false;
  }
  await commands.agregar(
    capture.bind(
      amount?.toCommand(item.variant.varianteId) ??
          AgregarProductoBorradorCommand(variantId: item.variant.varianteId),
    ),
  );
  return true;
}
