/// DDL v16 capturado desde AppDatabase en memoria; no abre datos del usuario.
const recognizedSupplierOrderLayoutSql = <String, String>{
  "supplier_order_layout_items":
      "CREATE TABLE \"supplier_order_layout_items\" (\"layout_id\" TEXT NOT NULL REFERENCES supplier_order_layouts (id) ON DELETE CASCADE, \"variant_id\" TEXT NOT NULL REFERENCES product_variants (id) ON DELETE RESTRICT, \"position\" INTEGER NOT NULL, PRIMARY KEY (\"layout_id\", \"variant_id\"), CHECK (typeof(position) = 'integer' AND position BETWEEN 0 AND 9007199254740991), UNIQUE (layout_id, position))",
  "recovery_revision_supplier_order_layout_items_delete":
      "CREATE TRIGGER recovery_revision_supplier_order_layout_items_delete AFTER DELETE ON supplier_order_layout_items BEGIN UPDATE recovery_local_state SET data_revision = data_revision + 1 WHERE singleton = 1; END",
  "recovery_revision_supplier_order_layout_items_insert":
      "CREATE TRIGGER recovery_revision_supplier_order_layout_items_insert AFTER INSERT ON supplier_order_layout_items BEGIN UPDATE recovery_local_state SET data_revision = data_revision + 1 WHERE singleton = 1; END",
  "recovery_revision_supplier_order_layout_items_update":
      "CREATE TRIGGER recovery_revision_supplier_order_layout_items_update AFTER UPDATE ON supplier_order_layout_items BEGIN UPDATE recovery_local_state SET data_revision = data_revision + 1 WHERE singleton = 1; END",
  "supplier_order_layouts":
      "CREATE TABLE \"supplier_order_layouts\" (\"id\" TEXT NOT NULL, \"active\" INTEGER NOT NULL DEFAULT 1 CHECK (\"active\" IN (0, 1)), \"version\" INTEGER NOT NULL DEFAULT 1, \"created_event_id\" TEXT NULL, \"last_event_id\" TEXT NULL, \"last_server_sequence\" INTEGER NULL, \"supplier_id\" TEXT NOT NULL UNIQUE REFERENCES suppliers (id) ON DELETE RESTRICT, PRIMARY KEY (\"id\"), CHECK (id = supplier_id), CHECK (version >= 1))",
  "recovery_revision_supplier_order_layouts_delete":
      "CREATE TRIGGER recovery_revision_supplier_order_layouts_delete AFTER DELETE ON supplier_order_layouts BEGIN UPDATE recovery_local_state SET data_revision = data_revision + 1 WHERE singleton = 1; END",
  "recovery_revision_supplier_order_layouts_insert":
      "CREATE TRIGGER recovery_revision_supplier_order_layouts_insert AFTER INSERT ON supplier_order_layouts BEGIN UPDATE recovery_local_state SET data_revision = data_revision + 1 WHERE singleton = 1; END",
  "recovery_revision_supplier_order_layouts_update":
      "CREATE TRIGGER recovery_revision_supplier_order_layouts_update AFTER UPDATE ON supplier_order_layouts BEGIN UPDATE recovery_local_state SET data_revision = data_revision + 1 WHERE singleton = 1; END",
};
