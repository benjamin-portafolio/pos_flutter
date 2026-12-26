import 'package:pos_flutter/data/local/drift/cash_rounding_schema.dart';
import 'package:pos_flutter/data/local/drift/card_payment_schema.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:pos_flutter/data/local/drift/barcode_schema.dart';
import 'package:pos_flutter/data/local/drift/offer_pricing_schema.dart';

/// Test-only reversal to construct an actual pre-v20 historical fixture, never a user DB.
/// Schema tests then remove their own later features from this accredited v19 base.
void removeLinePricingForHistoricalFixture(Database db) {
  if (db.select('PRAGMA user_version').single['user_version'] == 23) {
    if (db
        .select(
          'SELECT 1 FROM sale_payments WHERE cash_rounding_minor IS NOT NULL LIMIT 1',
        )
        .isNotEmpty) {
      throw StateError('No se puede descartar un ajuste de efectivo.');
    }
    db.execute('PRAGMA foreign_keys=OFF');
    final objects = db
        .select(
          "SELECT sql FROM sqlite_master WHERE tbl_name='sale_payments' AND type IN ('index','trigger') AND sql IS NOT NULL",
        )
        .map((r) => r['sql'] as String)
        .toList();
    var ddl =
        db
                .select(
                  "SELECT sql FROM sqlite_master WHERE name='sale_payments'",
                )
                .single['sql']
            as String;
    ddl = ddl
        .replaceFirst(
          RegExp(r'CREATE TABLE "?sale_payments"?'),
          'CREATE TABLE "sale_payments_before_rounding"',
        )
        .replaceFirst(cashRoundingAmountCheck, oldCashAmountCheck)
        .replaceFirst(cashRoundingChangeCheck, cardPaymentChangeCheck)
        .replaceFirst(', CHECK($cashRoundingCheck)', '')
        .replaceFirst(RegExp(r',\s*"cash_rounding_minor" INTEGER NULL'), '');
    final columns = db
        .select('PRAGMA table_info(sale_payments)')
        .where((r) => r['name'] != 'cash_rounding_minor')
        .map((r) => '"${r['name']}"')
        .join(',');
    db.execute(ddl);
    db.execute(
      'INSERT INTO sale_payments_before_rounding SELECT $columns FROM sale_payments',
    );
    db.execute('DROP TABLE sale_payments');
    db.execute(
      'ALTER TABLE sale_payments_before_rounding RENAME TO sale_payments',
    );
    for (final sql in objects) {
      db.execute(sql);
    }
    db.execute('PRAGMA user_version=22');
  }
  if (db.select('PRAGMA user_version').single['user_version'] == 22) {
    if (db
        .select("SELECT 1 FROM sale_payments WHERE method='card' LIMIT 1")
        .isNotEmpty) {
      throw StateError('No se puede descartar un cobro de tarjeta.');
    }
    db.execute('PRAGMA foreign_keys=OFF');
    final objects = db
        .select(
          "SELECT sql FROM sqlite_master WHERE tbl_name='sale_payments' AND type IN ('index','trigger') AND sql IS NOT NULL AND name NOT LIKE 'card_payment_%'",
        )
        .map((r) => r['sql'] as String)
        .toList();
    var ddl =
        db
                .select(
                  "SELECT sql FROM sqlite_master WHERE name='sale_payments'",
                )
                .single['sql']
            as String;
    ddl = ddl
        .replaceFirst(
          RegExp(r'CREATE TABLE "?sale_payments"?'),
          'CREATE TABLE "sale_payments_old"',
        )
        .replaceFirst(cardPaymentMethodCheck, oldPaymentMethodCheck)
        .replaceFirst(cardPaymentChangeCheck, oldPaymentChangeCheck)
        .replaceFirst(RegExp(r',\s*"card_payment_json" TEXT NULL'), '');
    final columns = db
        .select('PRAGMA table_info(sale_payments)')
        .where((r) => r['name'] != 'card_payment_json')
        .map((r) => '"${r['name']}"')
        .join(',');
    db.execute(ddl);
    db.execute(
      'INSERT INTO sale_payments_old SELECT $columns FROM sale_payments',
    );
    db.execute('DROP TABLE sale_payments');
    db.execute('ALTER TABLE sale_payments_old RENAME TO sale_payments');
    for (final object in objects) {
      db.execute(object);
    }
    db.execute('PRAGMA user_version=21');
  }
  if (db.select('PRAGMA user_version').single['user_version'] != 21) return;
  if (db
          .select(
            'SELECT 1 FROM sale_items WHERE price_snapshot_version=3 LIMIT 1',
          )
          .isNotEmpty ||
      db
          .select(
            'SELECT 1 FROM sales WHERE pricing_contract_version=3 LIMIT 1',
          )
          .isNotEmpty) {
    throw StateError('No se puede fabricar historia descartando v3.');
  }
  db.execute('PRAGMA foreign_keys=OFF');
  final objects = db
      .select(
        "SELECT sql FROM sqlite_master WHERE tbl_name='sales' AND type IN ('trigger','index') AND sql IS NOT NULL AND name NOT LIKE 'line_v3_%'",
      )
      .map((r) => r['sql'] as String)
      .toList();
  for (final t in ['sales', 'sale_items']) {
    for (final op in ['insert', 'update']) {
      db.execute('DROP TRIGGER line_v3_${t}_$op');
    }
  }
  db.execute('ALTER TABLE sale_items DROP COLUMN manual_price_metadata_json');
  db.execute(
    'ALTER TABLE sale_items DROP COLUMN consumption_configuration_key_present',
  );
  final ddl =
      (db
                  .select("SELECT sql FROM sqlite_master WHERE name='sales'")
                  .single['sql']
              as String)
          .replaceFirst(
            RegExp(r'CREATE TABLE "?sales"?'),
            'CREATE TABLE "sales_old"',
          )
          .replaceFirst(
            'pricing_contract_version IN (2,3)',
            'pricing_contract_version = 2',
          );
  db.execute(ddl);
  db.execute('INSERT INTO sales_old SELECT * FROM sales');
  db.execute('DROP TABLE sales');
  db.execute('ALTER TABLE sales_old RENAME TO sales');
  for (final s in [...objects, ...offerPricingTriggers]) {
    db.execute(s);
  }
  for (final name in ['barcode_claim_insert', 'barcode_claim_update']) {
    db.execute('DROP TRIGGER $name');
    db.execute(
      barcodeTriggers.singleWhere((s) => s.startsWith('CREATE TRIGGER $name ')),
    );
  }
  db.execute('PRAGMA user_version=19');
}
