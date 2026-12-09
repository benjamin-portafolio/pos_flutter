const loyaltyTableNames = ['customer_card_assignments', 'loyalty_movements'];

/// Additive v18 schema, exported from the real Drift create path.
const recognizedLoyaltySql = <String>[
  "CREATE TABLE \"customer_card_assignments\" (\"id\" TEXT NOT NULL, \"active\" INTEGER NOT NULL DEFAULT 1 CHECK (\"active\" IN (0, 1)), \"version\" INTEGER NOT NULL DEFAULT 1, \"created_event_id\" TEXT NULL, \"last_event_id\" TEXT NULL, \"last_server_sequence\" INTEGER NULL, \"card_id\" TEXT NOT NULL UNIQUE REFERENCES customer_cards (id), \"cliente_id\" TEXT NOT NULL REFERENCES clientes (id), PRIMARY KEY (\"id\"), CHECK(id = card_id), CHECK(version = 1))",
  "CREATE TABLE \"loyalty_movements\" (\"id\" TEXT NOT NULL, \"active\" INTEGER NOT NULL DEFAULT 1 CHECK (\"active\" IN (0, 1)), \"version\" INTEGER NOT NULL DEFAULT 1, \"created_event_id\" TEXT NULL, \"last_event_id\" TEXT NULL, \"last_server_sequence\" INTEGER NULL, \"sale_id\" TEXT NOT NULL REFERENCES sales (id), \"cliente_id\" TEXT NOT NULL REFERENCES clientes (id), \"kind\" TEXT NOT NULL, \"points_atoms\" TEXT NOT NULL, \"state\" TEXT NOT NULL, \"partial_cost\" INTEGER NOT NULL CHECK (\"partial_cost\" IN (0, 1)), \"occurred_at_ms\" INTEGER NOT NULL, PRIMARY KEY (\"id\"), CHECK(kind IN ('earn','reverse')), CHECK(state IN ('available','credit_pending','card_conflict','program_conflict')), CHECK(points_atoms = '0' OR (points_atoms NOT GLOB '*[^0-9]*' AND substr(points_atoms,1,1) BETWEEN '1' AND '9') OR (substr(points_atoms,1,1) = '-' AND length(points_atoms)>1 AND substr(points_atoms,2) NOT GLOB '*[^0-9]*' AND substr(points_atoms,2,1) BETWEEN '1' AND '9')), CHECK(version = 1))",
  "CREATE INDEX ix_loyalty_customer ON loyalty_movements (cliente_id, occurred_at_ms, id)",
];
final loyaltyExtraSql = <String>[
  for (final table in ['customer_card_assignments', 'loyalty_movements'])
    for (final op in ['INSERT', 'UPDATE', 'DELETE'])
      'CREATE TRIGGER recovery_revision_${table}_${op.toLowerCase()} AFTER $op ON $table BEGIN UPDATE recovery_local_state SET data_revision = data_revision + 1 WHERE singleton = 1; END',
];
