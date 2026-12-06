import '../sync/payloads/supplier_replenishment_patch.dart';
import '../edicion_masiva/cambio_explicito.dart';
import '../../domain/inventario/unidad_inventario.dart';
import '../commands/inventario/base_existencias_inventario.dart';

/// Cambios de catálogo, seguimiento y existencias de una variante identificada.
class ArticuloImportVarianteCambio {
  const ArticuloImportVarianteCambio({
    required this.id,
    required this.linea,
    this.replenishment = const SupplierReplenishmentPatch.preserve(),
    this.targetUnitId,
    this.offerPrice = const CambioExplicito.conservar(),
    required this.precioVentaMinor,
    this.nombre,
    this.precioCosteMinor,
    this.codigoBarras,
    this.generarCodigoBarras = false,
    this.seguimiento,
    this.recursoInventarioId,
    this.unidadInventario,
    this.actualizarProveedorActual = false,
    this.existenciasAtomic,
    this.baseExistencias,
  });
  final String id;
  final int linea;
  final String? nombre;
  final int precioVentaMinor;
  final SupplierReplenishmentPatch replenishment;
  final String? targetUnitId;
  final CambioExplicito<int?> offerPrice;
  final int? precioCosteMinor;
  final String? codigoBarras;

  /// Se resuelve después de confirmar y antes de guardar el lote.
  final bool generarCodigoBarras;
  final bool? seguimiento;
  final String? recursoInventarioId;

  /// Unidad revisada para crear o recuperar seguimiento desde el simplificado.
  final UnidadInventario? unidadInventario;
  final bool actualizarProveedorActual;

  /// Vacío conserva; cero establece un saldo físico de cero.
  final int? existenciasAtomic;
  final BaseExistenciasInventario? baseExistencias;
}
