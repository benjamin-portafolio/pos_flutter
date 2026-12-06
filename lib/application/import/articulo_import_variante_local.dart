import '../../domain/articulos/proveedor_variante.dart';
import '../../domain/inventario/unidad_inventario.dart';
import '../commands/inventario/base_existencias_inventario.dart';

/// Identidad y valores observados para revisar cambios, incluido el saldo
/// cuando el formato permite actualizarlo. No contiene historial.
class ArticuloImportVarianteLocal {
  const ArticuloImportVarianteLocal({
    required this.id,
    required this.productId,
    required this.activa,
    required this.sortOrder,
    this.currentSupplierId,
    this.targetStockAtomic,
    this.inventoryUnit,
    this.recoveryInventoryUnit,
    this.baseExistencias,
    this.proveedores = const [],
    this.offerPriceMinor,
    this.knowsOfferPrice = false,
    required this.precioVentaMinor,
    required this.seguimientoExistencias,
    this.nombre,
    this.precioCosteMinor,
    this.codigoBarras,
  });
  final String id;
  final String productId;
  final bool activa;
  final int sortOrder;
  final String? nombre;
  final int precioVentaMinor;
  final String? currentSupplierId;
  final int? targetStockAtomic;
  final UnidadInventario? inventoryUnit;

  /// Unidad del último recurso recordado, para reactivar sin cambiar su saldo.
  final UnidadInventario? recoveryInventoryUnit;
  final BaseExistenciasInventario? baseExistencias;
  final List<ProveedorVariante> proveedores;
  final int? offerPriceMinor;
  final bool knowsOfferPrice;
  final int? precioCosteMinor;
  final String? codigoBarras;
  final bool seguimientoExistencias;
}
