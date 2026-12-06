import 'package:drift/drift.dart';
import 'supplier_order_layouts.dart';
import 'product_variants.dart';

/// Hijo reemplazable del layout: comparte su versión y trazabilidad; no usa CommonFields.
class SupplierOrderLayoutItems extends Table {
  /// Configuración propietaria; eliminarla retira todas sus posiciones.
  TextColumn get layoutId => text().references(
    SupplierOrderLayouts,
    #id,
    onDelete: KeyAction.cascade,
  )();

  /// Variante identificada independientemente de su nombre o proveedor actual.
  TextColumn get variantId =>
      text().references(ProductVariants, #id, onDelete: KeyAction.restrict)();

  /// Posición no negativa, única dentro del listado del proveedor.
  IntColumn get position => integer()();
  @override
  Set<Column> get primaryKey => {layoutId, variantId};
  @override
  List<String> get customConstraints => [
    "CHECK (typeof(position) = 'integer' AND position BETWEEN 0 AND 9007199254740991)",
    'UNIQUE (layout_id, position)',
  ];
}
