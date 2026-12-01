import '../../../../../domain/articulos/articulo_detalle.dart';
import '../../../../../domain/inventario/inventory_quantity_codec.dart';
import '../../../../../domain/inventario/recurso_inventario_listado.dart';
import 'articulo_form_result.dart';
import 'recipe_component_form_result.dart';

/// Adapta el detalle persistido al formulario sin crear intenciones de escritura.
class ArticuloPreviewForm {
  static ArticuloFormResult fromDetalle(
    ArticuloDetalle detalle,
    List<RecursoInventarioListado> recursos,
  ) {
    final byId = {for (final recurso in recursos) recurso.id: recurso};
    RecursoInventarioListado resource(String id) {
      final value = byId[id];
      if (value == null) throw StateError('No se encontró el recurso $id.');
      return value;
    }

    String money(int value) =>
        '${value ~/ 100}.${(value % 100).toString().padLeft(2, '0')}';
    return ArticuloFormResult(
      nombre: detalle.nombre,
      categoriaId: detalle.categoriaId,
      saleConfiguration: detalle.saleConfiguration,
      variantes: detalle.variantes
          .map(
            (variant) => ArticuloFormVarianteResult.conProveedores(
              id: variant.id,
              proveedores: variant.proveedores,
              nombre: variant.nombre,
              precioVenta: money(variant.precioVentaMenor),
              costoEstandar: variant.costoEstandarMenor == null
                  ? null
                  : money(variant.costoEstandarMenor!),
              codigoBarras: variant.codigoBarras,
              barcodeSource: variant.barcodeSource,
              offerPriceMinor: variant.offerPriceMinor,
              currentSupplierId: variant.currentSupplierId,
              targetStockAtomic: variant.targetStockAtomic,
              minimumStockAtomic: variant.minimumStockAtomic,
              inventoryUnitId: variant.inventoryItemId == null
                  ? null
                  : resource(variant.inventoryItemId!).unidadPredeterminada.id,
              // Identidad del recurso ya vinculado. No es un campo capturable:
              // solo habilita el acceso a movimientos en el editor de variante.
              linkedInventoryItemId: variant.inventoryItemId,
              recipeComponents: variant.componentesReceta.entries
                  .map((entry) {
                    final recurso = resource(entry.key);
                    return RecipeComponentFormResult(
                      resource: recurso,
                      quantity: const InventoryQuantityCodec().formatAtomic(
                        entry.value,
                        recurso.unidadPredeterminada,
                      ),
                    );
                  })
                  .toList(growable: false),
            ),
          )
          .toList(growable: false),
    );
  }
}
