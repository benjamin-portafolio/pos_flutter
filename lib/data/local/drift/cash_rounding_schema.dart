import 'package:sqlite3/sqlite3.dart';
import 'card_payment_schema.dart';

const oldCashAmountCheck =
    'amount_minor >= 0 AND received_minor >= amount_minor AND received_minor <= 9007199254740991';
const cashRoundingAmountCheck =
    'amount_minor >= 0 AND received_minor >= amount_minor + COALESCE(cash_rounding_minor,0) AND received_minor <= 9007199254740991';
const cashRoundingChangeCheck =
    "((method = 'card' AND change_minor = 0) OR (method <> 'card' AND change_minor = received_minor - amount_minor - COALESCE(cash_rounding_minor,0)))";
const cashRoundingCheck =
    "cash_rounding_minor IS NULL OR (method = 'cash' AND cash_rounding_minor = ((amount_minor + 50) / 100) * 100 - amount_minor AND amount_minor + cash_rounding_minor <= 9007199254740991)";

String _transform(String ddl, {required bool reverse}) {
  final replacements = {
    oldCashAmountCheck: cashRoundingAmountCheck,
    cardPaymentChangeCheck: cashRoundingChangeCheck,
  };
  for (final entry in replacements.entries) {
    final before = reverse ? entry.value : entry.key;
    final after = reverse ? entry.key : entry.value;
    if (!ddl.contains(before)) {
      throw StateError('Esquema de pagos desconocido.');
    }
    ddl = ddl.replaceFirst(before, after);
  }
  const column = '"cash_rounding_minor" INTEGER NULL, ';
  const constraint = ', CHECK($cashRoundingCheck)';
  if (reverse) {
    if (!ddl.contains(column) || !ddl.contains(constraint)) {
      throw StateError('Falta contrato de redondeo.');
    }
    return ddl.replaceFirst(column, '').replaceFirst(constraint, '');
  }
  final pk = ddl.indexOf('PRIMARY KEY');
  if (pk < 0) throw StateError('PK ausente.');
  return '${ddl.substring(0, pk)}$column${ddl.substring(pk, ddl.lastIndexOf(')'))}$constraint)';
}

/// Reconstrucción transaccional de una huella v22; conserva todas las filas.
void addCashRoundingSchema(Database db) {
  var ddl =
      db
              .select(
                "SELECT sql FROM sqlite_master WHERE name='sale_payments' AND type='table'",
              )
              .single['sql']
          as String;
  final objects = db
      .select(
        "SELECT sql FROM sqlite_master WHERE tbl_name='sale_payments' AND type IN ('index','trigger') AND sql IS NOT NULL",
      )
      .map((r) => r['sql'] as String)
      .toList();
  ddl = _transform(ddl, reverse: false).replaceFirst(
    RegExp(r'CREATE TABLE "?sale_payments"?'),
    'CREATE TABLE "sale_payments_rounding"',
  );
  db.execute(ddl);
  final columns = db
      .select('PRAGMA table_info(sale_payments)')
      .map((r) => '"${r['name']}"')
      .join(',');
  db.execute(
    'INSERT INTO sale_payments_rounding ($columns) SELECT $columns FROM sale_payments',
  );
  db.execute('DROP TABLE sale_payments');
  db.execute('ALTER TABLE sale_payments_rounding RENAME TO sale_payments');
  for (final sql in objects) {
    db.execute(sql);
  }
}

/// Acredita el delta físico exacto contra la última huella v22, sin tocar datos.
bool hasRecognizedCashRoundingSchema(Database db) {
  if (db.select('PRAGMA user_version').single['user_version'] != 23) {
    return false;
  }
  final copy = sqlite3.openInMemory();
  try {
    final objects = db.select(
      "SELECT name,sql FROM sqlite_master WHERE sql IS NOT NULL AND name NOT LIKE 'sqlite_%' ORDER BY CASE type WHEN 'table' THEN 0 WHEN 'index' THEN 1 ELSE 2 END,name",
    );
    for (final row in objects) {
      var ddl = row['sql'] as String;
      if (row['name'] == 'sale_payments') ddl = _transform(ddl, reverse: true);
      copy.execute(ddl);
    }
    copy.execute('PRAGMA user_version=22');
    return hasRecognizedCardPaymentSchema(copy);
  } catch (_) {
    return false;
  } finally {
    copy.close();
  }
}
