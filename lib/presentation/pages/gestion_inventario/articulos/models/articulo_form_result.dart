import '../../../../../application/edicion_masiva/cambio_explicito.dart';
import '../../../../../domain/articulos/proveedor_variante.dart';
import 'package:flutter/foundation.dart';

import '../../../../../domain/articulos/sale_configuration.dart';
import 'recipe_component_form_result.dart';

@immutable
class ArticuloFormResult {
  const ArticuloFormResult({
    required this.nombre,
    required this.variantes,
    required this.categoriaId,
    required this.saleConfiguration,
    this.eliminarProducto = false,
  });

  final bool eliminarProducto;
  final String nombre;
  final List<ArticuloFormVarianteResult> variantes;
  final String? categoriaId;
  final SaleConfiguration saleConfiguration;
}

@immutable
class ArticuloFormVarianteResult {
  const ArticuloFormVarianteResult({
    this.id,
    required this.nombre,
    required this.precioVenta,
    required this.costoEstandar,
    this.codigoBarras,
    this.barcodeSource,
    this.inventoryUnitId,
    this.existenciaInicial,
    this.recipeComponents = const [],
    this.linkedInventoryItemId,
    this.offerPriceMinor,
    this.offerPrice = const CambioExplicito.conservar(),
    this.minimumStockAtomic,
    this.currentSupplierId,
    this.targetStockAtomic,
    this.currentSupplier = const CambioExplicito.conservar(),
    this.targetStock = const CambioExplicito.conservar(),
    this.minimumStock = const CambioExplicito.conservar(),
  }) : proveedores = null;

  ArticuloFormVarianteResult.conProveedores({
    this.id,
    required this.nombre,
    required this.precioVenta,
    required this.costoEstandar,
    this.codigoBarras,
    this.barcodeSource,
    this.inventoryUnitId,
    this.existenciaInicial,
    this.recipeComponents = const [],
    this.linkedInventoryItemId,
    this.offerPriceMinor,
    this.offerPrice = const CambioExplicito.conservar(),
    this.minimumStockAtomic,
    this.currentSupplierId,
    this.targetStockAtomic,
    this.currentSupplier = const CambioExplicito.conservar(),
    this.targetStock = const CambioExplicito.conservar(),
    this.minimumStock = const CambioExplicito.conservar(),
    List<ProveedorVariante>? proveedores,
  }) : proveedores = ProveedorVariante.canonical(proveedores);

  /// Conjunto completo del borrador; se persiste al guardar el artículo.
  final List<ProveedorVariante>? proveedores;
  final String? id;
  final String? nombre;
  final String precioVenta;
  final String? costoEstandar;

  /// Código de barras capturado. Dato de entrada del comando, no un campo de
  /// pantalla: la captura se agrega en la sesión de UI.
  final String? codigoBarras;
  final String? barcodeSource;
  final String? inventoryUnitId;
  final String? existenciaInicial;

  /// Valor persistido para precargar; no expresa una intención de escritura.
  final int? offerPriceMinor;
  final CambioExplicito<String?> offerPrice;
  final int? minimumStockAtomic;
  final String? currentSupplierId;
  final int? targetStockAtomic;
  final CambioExplicito<String?> currentSupplier;
  final CambioExplicito<String?> targetStock;

  /// Conserva por defecto, incluso para formularios de contratos legados.
  final CambioExplicito<String?> minimumStock;

  final List<RecipeComponentFormResult> recipeComponents;

  /// Recurso de inventario ya vinculado y persistido para esta variante.
  ///
  /// Solo identifica el recurso: no es un campo capturable ni una intención de
  /// cambio del artículo. Su presencia decide si la variante muestra la captura
  /// de existencia inicial o el acceso a movimientos de inventario.
  final String? linkedInventoryItemId;

  bool get seguimientoExistencias => inventoryUnitId != null;
  bool get usaReceta => recipeComponents.isNotEmpty;

  ArticuloFormVarianteResult copyWith({
    String? nombre,
    bool clearNombre = false,
    String? precioVenta,
    String? costoEstandar,
    bool clearCostoEstandar = false,
    String? codigoBarras,
    bool clearCodigoBarras = false,
    String? barcodeSource,
    String? inventoryUnitId,
    bool clearInventoryUnitId = false,
    String? existenciaInicial,
    bool clearExistenciaInicial = false,
    List<RecipeComponentFormResult>? recipeComponents,
    bool clearRecipeComponents = false,
    List<ProveedorVariante>? proveedores,
    CambioExplicito<String?>? offerPrice,
    CambioExplicito<String?>? minimumStock,
    CambioExplicito<String?>? currentSupplier,
    CambioExplicito<String?>? targetStock,
  }) {
    return ArticuloFormVarianteResult.conProveedores(
      id: id,
      proveedores: proveedores ?? this.proveedores,
      nombre: clearNombre ? null : nombre ?? this.nombre,
      precioVenta: precioVenta ?? this.precioVenta,
      costoEstandar: clearCostoEstandar
          ? null
          : costoEstandar ?? this.costoEstandar,
      barcodeSource: clearCodigoBarras
          ? null
          : barcodeSource ?? this.barcodeSource,
      codigoBarras: clearCodigoBarras
          ? null
          : codigoBarras ?? this.codigoBarras,
      inventoryUnitId: clearInventoryUnitId
          ? null
          : inventoryUnitId ?? this.inventoryUnitId,
      existenciaInicial: clearExistenciaInicial
          ? null
          : existenciaInicial ?? this.existenciaInicial,
      recipeComponents: clearRecipeComponents
          ? const []
          : recipeComponents ?? this.recipeComponents,
      linkedInventoryItemId: linkedInventoryItemId,
      offerPriceMinor: offerPriceMinor,
      offerPrice: offerPrice ?? this.offerPrice,
      currentSupplierId: currentSupplierId,
      targetStockAtomic: targetStockAtomic,
      currentSupplier: currentSupplier ?? this.currentSupplier,
      targetStock: targetStock ?? this.targetStock,
      minimumStockAtomic: minimumStockAtomic,
      minimumStock: minimumStock ?? this.minimumStock,
    );
  }
}
