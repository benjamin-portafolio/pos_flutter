import 'package:drift/drift.dart';
import 'common_fields.dart';
import 'suppliers.dart';

/// Orden predeterminado de pedidos, con versión independiente por proveedor.
class SupplierOrderLayouts extends Table with CommonFields {
  /// Proveedor propietario. id coincide con supplierId en este agregado.
  TextColumn get supplierId => text().unique().references(
    Suppliers,
    #id,
    onDelete: KeyAction.restrict,
  )();
  @override
  Set<Column> get primaryKey => {id};
  @override
  List<String> get customConstraints => [
    'CHECK (id = supplier_id)',
    'CHECK (version >= 1)',
  ];
}
