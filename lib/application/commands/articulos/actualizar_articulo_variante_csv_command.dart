import '../../sync/payloads/supplier_replenishment_patch.dart';
import '../../edicion_masiva/cambio_explicito.dart';
import '../inventario/base_existencias_inventario.dart';

/// Valores comerciales completos de una variante incluida en el CSV.
/// Costo/barcode vacíos retiran; oferta usa intención explícita y conserva
/// por defecto, incluidos los archivos que desconocen el campo.
class ActualizarArticuloVarianteCsvCommand {
  const ActualizarArticuloVarianteCsvCommand({
    required this.variantId,
    required this.nombre,
    this.replenishment = const SupplierReplenishmentPatch.preserve(),
    this.targetUnitId,
    this.offerPrice = const CambioExplicito.conservar(),
    required this.precioVentaMinor,
    required this.precioCosteMinor,
    required this.codigoBarras,
    this.seguimiento,
    this.recursoInventarioId,
    this.unidadInventarioId,
    this.actualizarProveedorActual = false,
    this.existenciasAtomic,
    this.baseExistencias,
  });

  final String variantId;
  final String? nombre;
  final int precioVentaMinor;
  final SupplierReplenishmentPatch replenishment;
  final String? targetUnitId;
  final CambioExplicito<int?> offerPrice;
  final int? precioCosteMinor;
  final String? codigoBarras;
  final bool? seguimiento;
  final String? recursoInventarioId;

  /// Unidad revisada para resolver automáticamente el seguimiento solicitado.
  final String? unidadInventarioId;

  /// Comparte el coste estándar con la cotización del proveedor indicado.
  final bool actualizarProveedorActual;
  final int? existenciasAtomic;
  final BaseExistenciasInventario? baseExistencias;
}
