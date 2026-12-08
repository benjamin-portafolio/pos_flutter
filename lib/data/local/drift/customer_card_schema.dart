const customerCardTableNames = [
  'loyalty_programs',
  'customer_card_batches',
  'customer_cards',
  'customer_card_documents',
];
final customerCardExtraSql = <String>[
  'CREATE UNIQUE INDEX ux_customer_card_original ON customer_card_documents(batch_id) WHERE is_original = 1',
  for (final table in customerCardTableNames)
    for (final op in ['INSERT', 'UPDATE', 'DELETE'])
      'CREATE TRIGGER recovery_revision_${table}_${op.toLowerCase()} AFTER $op ON $table BEGIN UPDATE recovery_local_state SET data_revision = data_revision + 1 WHERE singleton = 1; END',
];
