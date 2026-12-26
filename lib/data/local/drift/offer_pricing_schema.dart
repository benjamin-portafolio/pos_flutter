import 'card_payment_schema.dart';
import 'cash_rounding_schema.dart';
import 'short_customer_card_schema.dart';
import 'line_pricing_schema.dart';
import 'recognized_customer_card_sql.dart';
import 'loyalty_schema.dart';
import 'customer_card_schema.dart';
import 'recognized_supplier_order_layout_sql.dart';
import 'recognized_compact_barcode_sql.dart';
import 'recognized_barcode_date_tables.dart';
import 'barcode_schema.dart';
import 'barcode_reassignment_schema.dart';
import 'recognized_schema_v13.dart';
import 'supplier_order_schema.dart';
import 'recognized_schema_v10.dart';
import 'recognized_schema_v11.dart';
import 'recovery_revision_schema.dart';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'dart:convert';
import 'package:sqlite3/sqlite3.dart';
import 'recognized_schema_v8.dart';

/// Aditiva sobre la huella completa capturada; nunca se reescriben eventos.
const offerPricingColumns = <String, Map<String, String>>{
  'product_variants': {
    'offer_price_minor':
        "INTEGER NULL CHECK (offer_price_minor IS NULL OR (typeof(offer_price_minor) = 'integer' AND offer_price_minor BETWEEN 1 AND 9007199254740991 AND offer_price_minor <= sale_price_minor))",
  },
  'sales': {
    'pricing_contract_version':
        'INTEGER NULL CHECK (pricing_contract_version IS NULL OR pricing_contract_version = 2)',
    'pricing_mode':
        "TEXT NULL CHECK (pricing_mode IS NULL OR pricing_mode IN ('normal','offer'))",
  },
  'sale_items': {
    'price_snapshot_version': 'INTEGER NULL',
    'normal_price_minor_snapshot': 'INTEGER NULL',
    'offer_price_minor_snapshot': 'INTEGER NULL',
    'effective_price_source': 'TEXT NULL',
    'price_selection': 'TEXT NULL',
    'price_configuration_event_id': 'TEXT NULL',
  },
};

const _lineValid = """
(NEW.price_snapshot_version IS NULL AND NEW.normal_price_minor_snapshot IS NULL
 AND NEW.offer_price_minor_snapshot IS NULL AND NEW.effective_price_source IS NULL
 AND NEW.price_selection IS NULL AND NEW.price_configuration_event_id IS NULL)
OR (NEW.price_snapshot_version IS NOT NULL AND NEW.price_snapshot_version = 2
 AND typeof(NEW.normal_price_minor_snapshot) = 'integer'
 AND NEW.normal_price_minor_snapshot BETWEEN 1 AND 9007199254740991
 AND (NEW.offer_price_minor_snapshot IS NULL OR (typeof(NEW.offer_price_minor_snapshot) = 'integer'
 AND NEW.offer_price_minor_snapshot BETWEEN 1 AND NEW.normal_price_minor_snapshot))
 AND NEW.effective_price_source IS NOT NULL AND NEW.effective_price_source IN ('normal','offer')
 AND NEW.price_selection IS NOT NULL AND NEW.price_selection = 'inherit'
 AND NEW.price_configuration_event_id IS NOT NULL AND length(NEW.price_configuration_event_id) = 36
 AND ((NEW.effective_price_source = 'normal' AND NEW.unit_price_minor = NEW.normal_price_minor_snapshot)
 OR (NEW.effective_price_source = 'offer' AND NEW.offer_price_minor_snapshot IS NOT NULL
 AND NEW.unit_price_minor = NEW.offer_price_minor_snapshot)))
""";
const _saleValid = """
(NEW.pricing_contract_version IS NULL AND NEW.pricing_mode IS NULL)
OR (NEW.pricing_contract_version IS NULL AND NEW.status = 'borrador' AND NEW.pricing_mode = 'normal')
OR (NEW.pricing_contract_version IS NOT NULL AND NEW.pricing_contract_version = 2
 AND NEW.pricing_mode IS NOT NULL AND NEW.pricing_mode IN ('normal','offer'))
""";
final offerPricingTriggers = <String>[
  for (final operation in ['INSERT', 'UPDATE'])
    for (final table in ['sale_items', 'sales'])
      'CREATE TRIGGER offer_v2_${table}_${operation.toLowerCase()} BEFORE $operation ON $table '
          'WHEN NOT (${table == 'sale_items' ? _lineValid : _saleValid}) '
          "BEGIN SELECT RAISE(ABORT, 'Contrato de precio incoherente'); END",
];

String _normalize(String sql) => sql
    .replaceAll(RegExp('if not exists ', caseSensitive: false), '')
    .replaceAll(RegExp(r'\s+'), ' ')
    .trim();
Map<String, String> _fingerprint(Database db) => {
  for (final row in db.select(
    "SELECT name,sql FROM sqlite_master WHERE sql IS NOT NULL AND name NOT LIKE 'sqlite_%' ORDER BY name",
  ))
    row['name'] as String: sha256
        .convert(utf8.encode(_normalize(row['sql'] as String)))
        .toString(),
};
bool _same(Map<String, String> a, Map<String, String> b) =>
    a.length == b.length && a.entries.every((e) => b[e.key] == e.value);

// Construye la huella destino desde DDL reconocido, sin aceptar columnas sueltas.
Map<String, String>? _migratedFingerprint;
Map<String, String> _expectedMigrated() {
  return _migratedFingerprint ??= _buildExpected();
}

Map<String, String> _buildExpected() {
  final db = sqlite3.openInMemory();
  try {
    // DDL verificable del esquema anterior, no datos de ninguna terminal.
    for (final sql in recognizedSchemaV8Sql) {
      db.execute(sql);
    }
    _addOfferSchema(db);
    return _fingerprint(db);
  } finally {
    db.close();
  }
}

bool hasRecognizedOfferSchema(Database db) {
  final version = db.select('PRAGMA user_version').single['user_version'];
  final actual = _fingerprint(db);
  if (version == 10) {
    final expected = sqlite3.openInMemory();
    try {
      for (final ddl in recognizedSchemaV8Sql) {
        expected.execute(ddl);
      }
      _addOfferSchema(expected);
      expected.execute(recoveryStateDdl);
      for (final ddl in recoveryRevisionTriggers) {
        expected.execute(ddl);
      }
      final extended = _fingerprint(expected);
      final added = {
        for (final e in extended.entries)
          if (e.key == 'recovery_local_state' ||
              e.key.startsWith('recovery_revision_'))
            e.key: e.value,
      };
      if (!added.entries.every((e) => actual[e.key] == e.value)) return false;
      final base = Map<String, String>.from(actual)
        ..removeWhere((k, v) => added.containsKey(k));
      return _same(base, _expectedMigrated()) ||
          _same(base, recognizedFreshSchemaV9);
    } finally {
      expected.close();
    }
  }
  return db.select('PRAGMA user_version').single['user_version'] == 9 &&
      (_same(_fingerprint(db), _expectedMigrated()) ||
          _same(_fingerprint(db), recognizedFreshSchemaV9));
}

void _addOfferSchema(Database db) {
  for (final table in offerPricingColumns.entries) {
    for (final column in table.value.entries) {
      db.execute(
        'ALTER TABLE ${table.key} ADD COLUMN ${column.key} ${column.value}',
      );
    }
  }
  for (final sql in offerPricingTriggers) {
    db.execute(sql);
  }
}

/// Identificación completa de las dos rutas migradas y de creación Drift v11.
Map<String, String>? _orderMigrated, _orderFresh;
Map<String, String> _expectedOrders({required bool fresh}) {
  final cached = fresh ? _orderFresh : _orderMigrated;
  if (cached != null) return cached;
  final db = sqlite3.openInMemory();
  try {
    for (final ddl in (fresh ? recognizedFreshV10Sql : recognizedSchemaV8Sql)) {
      db.execute(ddl);
    }
    if (!fresh) {
      _addOfferSchema(db);
      db.execute(recoveryStateDdl);
    } else {
      for (final ddl in offerPricingTriggers) {
        db.execute(ddl);
      }
    }
    for (final ddl in recoveryRevisionTriggers) {
      db.execute(ddl);
    }
    _addSupplierOrderSchema(db);
    final result = _fingerprint(db);
    if (fresh) {
      _orderFresh = result;
    } else {
      _orderMigrated = result;
    }
    return result;
  } finally {
    db.close();
  }
}

Map<String, String>? _orderCreated;
Map<String, String> _expectedCreatedOrders() {
  if (_orderCreated != null) return _orderCreated!;
  final db = sqlite3.openInMemory();
  try {
    for (final ddl in [
      ...recognizedFreshV11Sql,
      ...offerPricingTriggers,
      ...recoveryRevisionTriggers,
      ...supplierOrderTriggers,
    ]) {
      db.execute(ddl);
    }
    return _orderCreated = _fingerprint(db);
  } finally {
    db.close();
  }
}

bool hasRecognizedSupplierOrderSchema(Database db) {
  if (db.select('PRAGMA user_version').single['user_version'] != 11) {
    return false;
  }
  final actual = _fingerprint(db);
  return _same(actual, _expectedOrders(fresh: false)) ||
      _same(actual, _expectedOrders(fresh: true)) ||
      _same(actual, _expectedCreatedOrders());
}

const sharedCashColumnDdl =
    'ALTER TABLE cash_sessions ADD COLUMN shared_state TEXT NULL';
final _sharedFingerprints = <Map<String, String>>[];
bool hasRecognizedSharedCashSchema(Database db) {
  if (db.select('PRAGMA user_version').single['user_version'] != 12) {
    return false;
  }
  if (_sharedFingerprints.isEmpty) {
    for (final route in [0, 1, 2, 3]) {
      final expected = sqlite3.openInMemory();
      try {
        _createSharedSchema(expected, route);
        _sharedFingerprints.add(_fingerprint(expected));
      } finally {
        expected.close();
      }
    }
  }
  return _sharedFingerprints.any(
    (expected) => _same(_fingerprint(db), expected),
  );
}

void _createSharedSchema(Database expected, int route) {
  if (route >= 2) {
    for (final ddl in [
      ...recognizedFreshV11Sql,
      ...offerPricingTriggers,
      ...recoveryRevisionTriggers,
      ...supplierOrderTriggers,
    ]) {
      // Fresh Drift puts this column before device_id; migrated databases append it.
      expected.execute(
        route == 3 && ddl.startsWith('CREATE TABLE "cash_sessions"')
            ? ddl.replaceFirst(
                '"device_id" TEXT NOT NULL',
                '"shared_state" TEXT NULL, "device_id" TEXT NOT NULL',
              )
            : ddl,
      );
    }
  } else {
    for (final ddl
        in (route == 1 ? recognizedFreshV10Sql : recognizedSchemaV8Sql)) {
      expected.execute(ddl);
    }
    if (route == 0) {
      _addOfferSchema(expected);
      expected.execute(recoveryStateDdl);
    } else {
      for (final ddl in offerPricingTriggers) {
        expected.execute(ddl);
      }
    }
    for (final ddl in recoveryRevisionTriggers) {
      expected.execute(ddl);
    }
    _addSupplierOrderSchema(expected);
  }
  if (route != 3) expected.execute(sharedCashColumnDdl);
}

void _addBarcodeSchema(Database db) {
  db.execute(barcodeSourceColumn);
  db.execute(
    "UPDATE product_variants SET barcode_source='unknown' WHERE barcode IS NOT NULL",
  );
  // Exact pre-date schema: never derive historical DDL from current tables.
  for (final sql in recognizedFreshV13Sql.where(
    (s) => s.startsWith('CREATE TABLE barcode_'),
  )) {
    db.execute(sql);
  }
  db.execute(
    'INSERT INTO barcode_local_claims SELECT barcode,id FROM product_variants WHERE barcode IS NOT NULL',
  );
  db.execute(barcodeHistoryClaims);
  for (final sql in recognizedFreshV13Sql.where(
    (s) => s.startsWith('CREATE TRIGGER barcode_'),
  )) {
    db.execute(sql);
  }
}

final _barcodeFingerprints = <Map<String, String>>[];
bool hasRecognizedBarcodeSchema(Database db) {
  if (db.select('PRAGMA user_version').single['user_version'] != 13) {
    return false;
  }
  if (_barcodeFingerprints.isEmpty) {
    for (final route in [0, 1, 2, 3, 4]) {
      final expected = sqlite3.openInMemory();
      try {
        if (route == 4) {
          for (final sql in recognizedFreshV13Sql) {
            expected.execute(sql);
          }
        } else {
          _createSharedSchema(expected, route);
          _addBarcodeSchema(expected);
        }
        _barcodeFingerprints.add(_fingerprint(expected));
      } finally {
        expected.close();
      }
    }
  }
  return _barcodeFingerprints.any((f) => _same(_fingerprint(db), f));
}

void _addBarcodeDates(Database db) {
  db.execute('ALTER TABLE barcode_local_issues ADD COLUMN $barcodeDateColumn');
  db.execute(
    'ALTER TABLE product_variants ADD COLUMN $barcodeVariantDateColumn',
  );
}

final _barcodeDateFingerprints = <Map<String, String>>[];
bool hasRecognizedBarcodeDateSchema(Database db) {
  if (db.select('PRAGMA user_version').single['user_version'] != 14) {
    return false;
  }
  if (_barcodeDateFingerprints.isEmpty) {
    for (final route in [0, 1, 2, 3, 4, 5]) {
      final expected = sqlite3.openInMemory();
      try {
        if (route >= 4) {
          for (final sql in recognizedFreshV13Sql) {
            final replacement = route == 5
                ? recognizedBarcodeDateTables.entries
                      .where(
                        (e) =>
                            sql.startsWith('CREATE TABLE "${e.key}" ') ||
                            sql.startsWith('CREATE TABLE ${e.key} '),
                      )
                      .firstOrNull
                      ?.value
                : null;
            expected.execute(replacement ?? sql);
          }
        } else {
          _createSharedSchema(expected, route);
          _addBarcodeSchema(expected);
        }
        // Fresh CREATE and ALTER serialize differently; both are accredited.
        if (route != 5) _addBarcodeDates(expected);
        _barcodeDateFingerprints.add(_fingerprint(expected));
      } finally {
        expected.close();
      }
    }
  }
  return _barcodeDateFingerprints.any((f) => _same(_fingerprint(db), f));
}

void _addCompactBarcodes(Database db) {
  db.execute(
    'ALTER TABLE barcode_local_blocks ADD COLUMN $barcodeBlockFormatColumn',
  );
  db.execute(
    'ALTER TABLE barcode_requests ADD COLUMN $barcodeRequestFormatColumn',
  );
  for (final op in ['insert', 'update']) {
    db.execute('DROP TRIGGER barcode_claim_$op');
    db.execute(
      barcodeTriggers.firstWhere(
        (s) => s.startsWith('CREATE TRIGGER barcode_claim_$op '),
      ),
    );
  }
}

final _compactBarcodeFingerprints = <Map<String, String>>[];
bool hasRecognizedCompactBarcodeSchema(Database db) {
  if (db.select('PRAGMA user_version').single['user_version'] != 15) {
    return false;
  }
  if (_compactBarcodeFingerprints.isEmpty) {
    for (final route in [0, 1, 2, 3, 4, 5, 6]) {
      final expected = sqlite3.openInMemory();
      try {
        if (route >= 4) {
          for (final sql in recognizedFreshV13Sql) {
            final dateReplacement = route >= 5
                ? recognizedBarcodeDateTables.entries
                      .where(
                        (e) =>
                            sql.startsWith('CREATE TABLE "${e.key}" ') ||
                            sql.startsWith('CREATE TABLE ${e.key} '),
                      )
                      .firstOrNull
                      ?.value
                : null;
            final compactReplacement = route == 6
                ? recognizedCompactBarcodeSql.entries
                      .where(
                        (e) =>
                            sql.startsWith('CREATE TABLE ${e.key} ') ||
                            sql.startsWith('CREATE TRIGGER ${e.key} '),
                      )
                      .firstOrNull
                      ?.value
                : null;
            expected.execute(compactReplacement ?? dateReplacement ?? sql);
          }
        } else {
          _createSharedSchema(expected, route);
          _addBarcodeSchema(expected);
        }
        if (route < 5) _addBarcodeDates(expected);
        if (route != 6) _addCompactBarcodes(expected);
        _compactBarcodeFingerprints.add(_fingerprint(expected));
      } finally {
        expected.close();
      }
    }
  }
  return _compactBarcodeFingerprints.any((f) => _same(_fingerprint(db), f));
}

bool hasRecognizedSupplierOrderLayoutSchema(Database db) {
  if (db.select('PRAGMA user_version').single['user_version'] != 16) {
    return false;
  }
  final additions = sqlite3.openInMemory();
  try {
    for (final sql in recognizedSupplierOrderLayoutSql.values) {
      additions.execute(sql);
    }
    final extra = _fingerprint(additions);
    final actual = _fingerprint(db);
    if (!extra.entries.every((e) => actual[e.key] == e.value)) return false;
    actual.removeWhere((key, _) => extra.containsKey(key));
    if (_compactBarcodeFingerprints.isEmpty) {
      additions.execute('PRAGMA user_version = 15');
      hasRecognizedCompactBarcodeSchema(additions);
    }
    return _compactBarcodeFingerprints.any((f) => _same(actual, f));
  } finally {
    additions.close();
  }
}

bool hasRecognizedCustomerCardSchema(Database db) {
  if (![
    17,
    18,
    19,
    20,
  ].contains(db.select('PRAGMA user_version').single['user_version'])) {
    return false;
  }
  final additions = sqlite3.openInMemory();
  try {
    for (final ddl in [...recognizedCustomerCardSql, ...customerCardExtraSql]) {
      additions.execute(
        db.select('PRAGMA user_version').single['user_version'] >= 19
            ? ddl.replaceFirst('length(code) = 26', 'length(code) IN (14,26)')
            : ddl,
      );
    }
    final extra = _fingerprint(additions), actual = _fingerprint(db);
    if (db.select('PRAGMA user_version').single['user_version'] == 20) {
      for (var i = 0; i < barcodeReassignmentTriggers.length; i++) {
        final name = barcodeReassignmentTriggerNames[i];
        final expected = sha256
            .convert(utf8.encode(_normalize(barcodeReassignmentTriggers[i])))
            .toString();
        if (actual[name] != expected) return false;
        final original = barcodeTriggers.firstWhere(
          (s) => s.startsWith('CREATE TRIGGER $name '),
        );
        actual[name] = sha256
            .convert(utf8.encode(_normalize(original)))
            .toString();
      }
    }

    if (!extra.entries.every((e) => actual[e.key] == e.value)) return false;
    actual.removeWhere((key, _) => extra.containsKey(key));
    if (db.select('PRAGMA user_version').single['user_version'] >= 18) {
      final loyalty = sqlite3.openInMemory();
      try {
        for (final ddl in [...recognizedLoyaltySql, ...loyaltyExtraSql]) {
          loyalty.execute(ddl);
        }
        final fp = _fingerprint(loyalty);
        if (!fp.entries.every((e) => actual[e.key] == e.value)) return false;
        actual.removeWhere((k, _) => fp.containsKey(k));
      } finally {
        loyalty.close();
      }
    }
    final layouts = sqlite3.openInMemory();
    try {
      for (final ddl in recognizedSupplierOrderLayoutSql.values) {
        layouts.execute(ddl);
      }
      final layoutFp = _fingerprint(layouts);
      if (!layoutFp.entries.every((e) => actual[e.key] == e.value)) {
        return false;
      }
      actual.removeWhere((k, _) => layoutFp.containsKey(k));
      if (_compactBarcodeFingerprints.isEmpty) {
        layouts.execute('PRAGMA user_version=15');
        hasRecognizedCompactBarcodeSchema(layouts);
      }
      return _compactBarcodeFingerprints.any((f) => _same(actual, f));
    } finally {
      layouts.close();
    }
  } finally {
    additions.close();
  }
}

/// Full v21 fingerprint: reverse only the exact v3 delta, then verify known v20 DDL.
bool hasRecognizedLinePricingSchema(Database db) {
  if (db.select('PRAGMA user_version').single['user_version'] != 21) {
    return false;
  }
  final actual = _fingerprint(db);
  for (final ddl in linePricingTriggers) {
    final name = ddl.split(' ')[2];
    if (actual[name] !=
        sha256.convert(utf8.encode(_normalize(ddl))).toString()) {
      return false;
    }
  }
  final copy = sqlite3.openInMemory();
  try {
    final rows = db.select(
      "SELECT type,name,sql FROM sqlite_master WHERE sql IS NOT NULL AND name NOT LIKE 'sqlite_%' ORDER BY CASE type WHEN 'table' THEN 0 WHEN 'index' THEN 1 ELSE 2 END,name",
    );
    for (final row in rows) {
      if (linePricingTriggers.any((ddl) => ddl.split(' ')[2] == row['name'])) {
        continue;
      }
      var ddl = row['sql'] as String;
      if (row['name'] == 'sales') {
        const newCheck =
            'pricing_contract_version IS NULL OR pricing_contract_version IN (2,3)';
        if (!ddl.contains(newCheck)) return false;
        ddl = ddl.replaceFirst(
          newCheck,
          'pricing_contract_version IS NULL OR pricing_contract_version = 2',
        );
      }
      if (row['name'] == 'sale_items') {
        for (final pattern in [
          RegExp(r',\s*"manual_price_metadata_json" TEXT NULL'),
          RegExp(
            r',\s*"consumption_configuration_key_present" INTEGER NOT NULL DEFAULT 1 CHECK \("consumption_configuration_key_present" IN \(0, 1\)\)',
          ),
        ]) {
          if (pattern.allMatches(ddl).length != 1) return false;
          ddl = ddl.replaceFirst(pattern, '');
        }
      }
      copy.execute(ddl);
    }
    for (final ddl in offerPricingTriggers) {
      copy.execute(ddl);
    }
    copy.execute('PRAGMA user_version=20');
    return hasRecognizedCustomerCardSchema(copy);
  } catch (_) {
    return false;
  } finally {
    copy.close();
  }
}

void _addSupplierOrderLayoutSchema(Database db) {
  for (final sql in recognizedSupplierOrderLayoutSql.values) {
    db.execute(sql);
  }
}

void _addSupplierOrderSchema(Database db) {
  db.execute(
    'ALTER TABLE product_variants ADD COLUMN current_supplier_id TEXT NULL',
  );
  db.execute(
    "ALTER TABLE product_variants ADD COLUMN target_stock_atomic INTEGER NULL CHECK (target_stock_atomic IS NULL OR (typeof(target_stock_atomic) = 'integer' AND target_stock_atomic BETWEEN 0 AND 9007199254740991))",
  );
  for (final ddl in [...supplierOrderTables, ...supplierOrderTriggers]) {
    db.execute(ddl);
  }
}

/// Inspecciona una copia recuperable antes de abrir el original.
Future<void> prepareAppDatabase(
  File file, {
  void Function(Database)? afterAlterForTesting,
}) async {
  if (!await file.exists()) return;
  // SQLite puede escribir marcas de lectores en SHM incluso en readOnly.
  // Inspeccionar una copia con sus sidecars mantiene el desconocido byte a byte.
  final probeDir = await Directory.systemTemp.createTemp('pos-schema-probe-');
  final probe = File('${probeDir.path}/database');
  bool current;
  bool legacy;
  try {
    for (final suffix in ['', '-wal', '-shm', '-journal']) {
      final source = File('${file.path}$suffix');
      if (await source.exists()) await source.copy('${probe.path}$suffix');
    }
    // Un hot journal requiere rollback incluso para consultar user_version.
    // Solo la copia se abre con escritura hasta acreditar esquema e integridad.
    final inspection = sqlite3.open(probe.path);
    try {
      current =
          hasRecognizedCashRoundingSchema(inspection) ||
          hasRecognizedCardPaymentSchema(inspection) ||
          hasRecognizedLinePricingSchema(inspection) ||
          hasRecognizedOfferSchema(inspection) ||
          hasRecognizedSupplierOrderSchema(inspection) ||
          hasRecognizedSharedCashSchema(inspection) ||
          hasRecognizedBarcodeSchema(inspection) ||
          hasRecognizedBarcodeDateSchema(inspection) ||
          hasRecognizedCompactBarcodeSchema(inspection) ||
          hasRecognizedSupplierOrderLayoutSchema(inspection) ||
          hasRecognizedCustomerCardSchema(inspection);
      legacy =
          inspection.select('PRAGMA user_version').single['user_version'] ==
              8 &&
          _same(_fingerprint(inspection), recognizedSchemaV8);
      if (current || legacy) _validate(inspection);
    } finally {
      inspection.close();
    }
  } finally {
    await probeDir.delete(recursive: true);
  }
  if (!legacy && !current) {
    throw StateError(
      'Esquema SQLite no reconocido. Archivo conservado; se requiere una ruta de migración acreditada.',
    );
  }
  if (await File('${file.path}-journal').exists()) {
    // Conservar evidencia durable antes de que SQLite recupere el original.
    // No borrar el journal: SQLite decide qué transacción debe revertirse.
    final preserved = await file.parent.createTemp('pos-before-rollback-');
    for (final suffix in ['', '-wal', '-shm', '-journal']) {
      final source = File('${file.path}$suffix');
      if (await source.exists()) {
        await source.copy('${preserved.path}/database$suffix');
      }
    }
  }
  final db = sqlite3.open(file.path);
  try {
    if (current &&
        db.select('PRAGMA user_version').single['user_version'] == 23) {
      // Recheck the original too: the file may have changed after its probe copy.
      if (!hasRecognizedCashRoundingSchema(db)) {
        throw StateError('El esquema cambió durante la apertura.');
      }
      _validate(db);
      return;
    }
    // La reconstrucción de customer_cards conserva sus FK entrantes.
    db.execute('PRAGMA foreign_keys = OFF');
    db.execute('BEGIN IMMEDIATE');
    try {
      if (!(hasRecognizedCardPaymentSchema(db) ||
          hasRecognizedLinePricingSchema(db) ||
          hasRecognizedCustomerCardSchema(db) ||
          hasRecognizedSupplierOrderLayoutSchema(db) ||
          hasRecognizedCompactBarcodeSchema(db) ||
          hasRecognizedBarcodeDateSchema(db) ||
          hasRecognizedBarcodeSchema(db) ||
          hasRecognizedSharedCashSchema(db) ||
          hasRecognizedSupplierOrderSchema(db) ||
          hasRecognizedOfferSchema(db) ||
          (db.select('PRAGMA user_version').single['user_version'] == 8 &&
              _same(_fingerprint(db), recognizedSchemaV8)))) {
        throw StateError('El esquema cambió durante la apertura.');
      }
      _validate(db);
      final version = db.select('PRAGMA user_version').single['user_version'];

      if (version < 11) {
        if (version == 8) _addOfferSchema(db);
        if (version != 10) {
          db.execute(recoveryStateDdl);
          db.execute('INSERT INTO recovery_local_state(singleton) VALUES (1)');
          for (final ddl in recoveryRevisionTriggers) {
            db.execute(ddl);
          }
        }
        _addSupplierOrderSchema(db);
      }
      if (version < 12) db.execute(sharedCashColumnDdl);
      if (version < 13) _addBarcodeSchema(db);
      if (version < 14) _addBarcodeDates(db);
      if (version < 15) _addCompactBarcodes(db);
      if (version < 16) _addSupplierOrderLayoutSchema(db);
      if (version < 17) {
        for (final ddl in [
          ...recognizedCustomerCardSql,
          ...customerCardExtraSql,
        ]) {
          db.execute(ddl);
        }
      }
      if (version < 18) {
        for (final ddl in [...recognizedLoyaltySql, ...loyaltyExtraSql]) {
          db.execute(ddl);
        }
      }
      if (version < 19) addShortCustomerCardSchema(db);
      if (version < 21) {
        for (final name in ['barcode_claim_insert', 'barcode_claim_update']) {
          db.execute('DROP TRIGGER $name');
        }
        for (final ddl in barcodeReassignmentTriggers) {
          db.execute(ddl);
        }
        db.execute('PRAGMA user_version = 20');
        if (!hasRecognizedCustomerCardSchema(db)) {
          throw StateError('Base v20 intermedia desconocida.');
        }
        addLinePricingSchema(db);
        db.execute('PRAGMA user_version = 21');
      }
      if (version < 22) {
        if (!hasRecognizedLinePricingSchema(db)) {
          throw StateError('Base v21 intermedia desconocida.');
        }
        addCardPaymentSchema(db);
        db.execute('PRAGMA user_version = 22');
      }
      if (!hasRecognizedCardPaymentSchema(db)) {
        throw StateError('Base v22 intermedia desconocida.');
      }
      addCashRoundingSchema(db);
      afterAlterForTesting?.call(db);
      db.execute('PRAGMA user_version = 23');
      _validate(db);
      if (!hasRecognizedCashRoundingSchema(db)) {
        throw StateError('Esquema migrado inesperado.');
      }
      db.execute('COMMIT');
    } catch (_) {
      db.execute('ROLLBACK');
      rethrow;
    }
  } finally {
    db.close();
  }
}

void _validate(Database db) {
  if (db.select('PRAGMA integrity_check').single.values.single != 'ok' ||
      db.select('PRAGMA foreign_key_check').isNotEmpty) {
    throw StateError('Base inválida; no se modificará.');
  }
}
