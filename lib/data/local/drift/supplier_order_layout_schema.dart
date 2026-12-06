/// El DDL de las tablas se acredita contra la creación Drift en memoria.
const supplierOrderLayoutTableNames = [
  'supplier_order_layouts',
  'supplier_order_layout_items',
];
final supplierOrderLayoutRevisionTriggers = [
  for (final table in supplierOrderLayoutTableNames)
    for (final op in ['INSERT', 'UPDATE', 'DELETE'])
      'CREATE TRIGGER recovery_revision_${table}_${op.toLowerCase()} AFTER $op ON $table BEGIN UPDATE recovery_local_state SET data_revision = data_revision + 1 WHERE singleton = 1; END',
];
