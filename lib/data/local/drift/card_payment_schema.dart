import 'package:sqlite3/sqlite3.dart';
import 'offer_pricing_schema.dart' show hasRecognizedLinePricingSchema;

const oldPaymentMethodCheck = "method IN ('cash', 'transfer')";
const cardPaymentMethodCheck = "method IN ('cash', 'transfer', 'card')";
const oldPaymentChangeCheck = 'change_minor = received_minor - amount_minor';
const cardPaymentChangeCheck =
    "((method = 'card' AND change_minor = 0) OR (method <> 'card' AND change_minor = received_minor - amount_minor))";
const _cardValid = """
CASE WHEN NEW.method = 'card' THEN
 CASE WHEN NEW.card_payment_json IS NULL THEN 0 WHEN json_valid(NEW.card_payment_json) THEN
 json_type(NEW.card_payment_json)='object'
 AND json_type(NEW.card_payment_json,'\$.commission_bps')='integer'
 AND json_extract(NEW.card_payment_json,'\$.commission_bps') BETWEEN 0 AND 9999
 AND json_type(NEW.card_payment_json,'\$.charge_customer') IN ('true','false')
 AND json_type(NEW.card_payment_json,'\$.charged_minor')='integer'
 AND json_extract(NEW.card_payment_json,'\$.charged_minor')=NEW.received_minor
 AND json_type(NEW.card_payment_json,'\$.fee_minor')='integer'
 AND json_extract(NEW.card_payment_json,'\$.fee_minor') BETWEEN 0 AND NEW.received_minor
 AND json_type(NEW.card_payment_json,'\$.net_minor')='integer'
 AND json_extract(NEW.card_payment_json,'\$.net_minor')=NEW.received_minor-json_extract(NEW.card_payment_json,'\$.fee_minor')
 AND ((json_extract(NEW.card_payment_json,'\$.charge_customer')=0 AND NEW.received_minor=NEW.amount_minor)
 OR (json_extract(NEW.card_payment_json,'\$.charge_customer')=1 AND json_extract(NEW.card_payment_json,'\$.net_minor')=NEW.amount_minor))
 ELSE 0 END
ELSE NEW.card_payment_json IS NULL END
""";
final cardPaymentTriggers = [
  for (final op in ['INSERT', 'UPDATE'])
    'CREATE TRIGGER card_payment_${op.toLowerCase()} BEFORE $op ON sale_payments '
        "WHEN NOT COALESCE(($_cardValid),0) BEGIN SELECT RAISE(ABORT,'Desglose de tarjeta inválido'); END",
];

/// Solo se llama sobre una huella v21 acreditada, dentro de transacción y sin FK.
void addCardPaymentSchema(Database db) {
  var ddl =
      db
              .select(
                "SELECT sql FROM sqlite_master WHERE type='table' AND name='sale_payments'",
              )
              .single['sql']
          as String;
  if (!ddl.contains(oldPaymentMethodCheck) ||
      !ddl.contains(oldPaymentChangeCheck)) {
    throw StateError('Esquema previo de pagos desconocido.');
  }
  final objects = db
      .select(
        "SELECT sql FROM sqlite_master WHERE tbl_name='sale_payments' AND type IN ('index','trigger') AND sql IS NOT NULL",
      )
      .map((r) => r['sql'] as String)
      .toList();
  ddl = ddl
      .replaceFirst(
        RegExp(r'CREATE TABLE "?sale_payments"?'),
        'CREATE TABLE "sale_payments_card"',
      )
      .replaceFirst(oldPaymentMethodCheck, cardPaymentMethodCheck)
      .replaceFirst(oldPaymentChangeCheck, cardPaymentChangeCheck);
  // Columna antes de las restricciones de tabla: válido también para DDL histórico.
  final insert = ddl.indexOf('PRIMARY KEY');
  if (insert < 0) throw StateError('PK de pagos ausente.');
  ddl =
      '${ddl.substring(0, insert)}"card_payment_json" TEXT NULL, ${ddl.substring(insert)}';
  db.execute(ddl);
  final columns = db
      .select('PRAGMA table_info(sale_payments)')
      .map((r) => '"${r['name']}"')
      .join(',');
  db.execute(
    'INSERT INTO sale_payments_card ($columns) SELECT $columns FROM sale_payments',
  );
  db.execute('DROP TABLE sale_payments');
  db.execute('ALTER TABLE sale_payments_card RENAME TO sale_payments');
  for (final sql in [...objects, ...cardPaymentTriggers]) {
    db.execute(sql);
  }
}

/// Revierte únicamente el delta exacto en una copia en memoria y acredita v21.
bool hasRecognizedCardPaymentSchema(Database db) {
  if (db.select('PRAGMA user_version').single['user_version'] != 22) {
    return false;
  }
  String normalize(String s) => s.replaceAll(RegExp(r'\s+'), ' ').trim();
  final rows = db.select(
    "SELECT type,name,sql FROM sqlite_master WHERE sql IS NOT NULL AND name NOT LIKE 'sqlite_%' ORDER BY CASE type WHEN 'table' THEN 0 WHEN 'index' THEN 1 ELSE 2 END,name",
  );
  final copy = sqlite3.openInMemory();
  try {
    for (final expected in cardPaymentTriggers) {
      final matches = rows.where((r) => r['name'] == expected.split(' ')[2]);
      if (matches.length != 1 ||
          normalize(matches.single['sql'] as String) != normalize(expected)) {
        return false;
      }
    }
    for (final row in rows) {
      if (cardPaymentTriggers.any((s) => s.split(' ')[2] == row['name'])) {
        continue;
      }
      var ddl = row['sql'] as String;
      if (row['name'] == 'sale_payments') {
        if (!ddl.contains(cardPaymentMethodCheck) ||
            !ddl.contains(cardPaymentChangeCheck)) {
          return false;
        }
        ddl = ddl
            .replaceFirst(cardPaymentMethodCheck, oldPaymentMethodCheck)
            .replaceFirst(cardPaymentChangeCheck, oldPaymentChangeCheck);
        final column = RegExp(r',\s*"card_payment_json" TEXT NULL');
        if (column.allMatches(ddl).length != 1) return false;
        ddl = ddl.replaceFirst(column, '');
      }
      copy.execute(ddl);
    }
    copy.execute('PRAGMA user_version=21');
    return hasRecognizedLinePricingSchema(copy);
  } catch (_) {
    return false;
  } finally {
    copy.close();
  }
}
