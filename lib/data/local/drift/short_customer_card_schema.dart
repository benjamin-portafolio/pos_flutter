import 'package:sqlite3/sqlite3.dart';

import 'customer_card_schema.dart';
import 'recognized_customer_card_sql.dart';

/// v19 amplía el CHECK; conserva códigos, asignaciones, eventos y documentos.
/// Ejecutar dentro de la transacción de prepareAppDatabase, con FK desactivadas.
void addShortCustomerCardSchema(Database db) {
  final ddl = recognizedCustomerCardSql.singleWhere(
    (s) => s.startsWith('CREATE TABLE "customer_cards" '),
  );
  db.execute(
    ddl
        .replaceFirst('"customer_cards"', '"customer_cards_short"')
        .replaceFirst('length(code) = 26', 'length(code) IN (14,26)'),
  );
  db.execute('INSERT INTO customer_cards_short SELECT * FROM customer_cards');
  db.execute('DROP TABLE customer_cards');
  db.execute('ALTER TABLE customer_cards_short RENAME TO customer_cards');
  for (final trigger in customerCardExtraSql.where(
    (s) => s.contains(' ON customer_cards '),
  )) {
    db.execute(trigger);
  }
}
