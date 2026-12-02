import 'package:pos_flutter/data/local/drift/recognized_barcode_date_tables.dart';
import 'package:pos_flutter/data/local/drift/recognized_schema_v13.dart';
import 'dart:convert';
import 'package:pos_flutter/data/local/drift/barcode_schema.dart';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:pos_flutter/data/local/drift/offer_pricing_schema.dart';
import 'package:pos_flutter/data/local/drift/recognized_schema_v11.dart';
import 'package:pos_flutter/data/local/drift/recovery_revision_schema.dart';
import 'package:pos_flutter/data/local/drift/supplier_order_schema.dart';
import 'package:pos_flutter/data/local/drift/current_database_schema.dart';

void main() {
  late Directory dir;
  late File file;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('barcode-migration-');
    file = File('${dir.path}/db');
    final db = sqlite3.open(file.path);
    for (final sql in [
      ...recognizedFreshV11Sql,
      ...offerPricingTriggers,
      ...recoveryRevisionTriggers,
      ...supplierOrderTriggers,
      sharedCashColumnDdl,
    ]) {
      db.execute(sql);
    }
    db.execute('PRAGMA user_version=12');
    db.execute('INSERT INTO recovery_local_state(singleton) VALUES(1)');
    db.execute(
      "INSERT INTO products(id,name,sale_mode) VALUES('p','legacy','unit')",
    );
    db.execute(
      "INSERT INTO product_variants(id,product_id,barcode,sale_price_minor,sort_order) VALUES('v1','p','00123',100,0),('v2','p','00123',100,1),('v3','p',NULL,100,2)",
    );
    db.close();
  });
  tearDown(() async => dir.delete(recursive: true));
  test(
    'migrates accredited v12, preserves duplicates, assigns unknown and keeps standalone refs empty',
    () async {
      await prepareAppDatabase(file);
      final db = sqlite3.open(file.path);
      addTearDown(db.close);
      expect(hasCurrentAppDatabaseSchema(db), isTrue);
      expect(
        db
            .select('SELECT barcode_source FROM product_variants ORDER BY id')
            .map((r) => r['barcode_source']),
        ['unknown', 'unknown', null],
      );
      expect(db.select('SELECT * FROM barcode_local_claims').length, 2);
      expect(db.select('SELECT * FROM event_refs'), isEmpty);
      db.execute(
        "UPDATE product_variants SET sale_price_minor=200 WHERE id='v1'",
      );
      expect(
        () => db.execute(
          "INSERT INTO product_variants(id,product_id,barcode,barcode_source,sale_price_minor,sort_order) VALUES('v4','p','00123','manual',100,3)",
        ),
        throwsA(isA<SqliteException>()),
      );
      db.execute(
        "UPDATE product_variants SET barcode=NULL,barcode_source=NULL WHERE id='v1'",
      );
      expect(db.select('SELECT * FROM barcode_local_claims').length, 2);
      expect(db.select('PRAGMA integrity_check').single.values.single, 'ok');
    },
  );
  test(
    'bootstrap reconstructs a retired code that exists only in event history',
    () async {
      await prepareAppDatabase(file);
      final db = sqlite3.open(file.path);
      addTearDown(db.close);
      db.execute(
        "INSERT INTO events(event_id,aggregate_type,aggregate_id,event_type,device_id,user_id,created_at_local,payload,delivery_status) VALUES('history','product','p','producto_actualizado','d','u',1,?,'delivered')",
        [
          jsonEncode({
            'before': {
              'variants': [
                {'variant_id': 'v1', 'barcode': '000987'},
              ],
            },
            'after': {'variants': []},
          }),
        ],
      );
      db.execute(barcodeHistoryClaims);
      expect(
        db
            .select(
              "SELECT variant_id FROM barcode_local_claims WHERE barcode='000987'",
            )
            .single['variant_id'],
        'v1',
      );
      expect(
        () => db.execute(
          "INSERT INTO product_variants(id,product_id,barcode,barcode_source,sale_price_minor,sort_order) VALUES('new','p','000987','manual',100,3)",
        ),
        throwsA(isA<SqliteException>()),
      );
    },
  );
  test(
    'migration rollback preserves version, data and original schema after injected failure',
    () async {
      await expectLater(
        prepareAppDatabase(
          file,
          afterAlterForTesting: (_) => throw StateError('abort'),
        ),
        throwsStateError,
      );
      final db = sqlite3.open(file.path);
      expect(hasRecognizedSharedCashSchema(db), isTrue);
      expect(db.select('SELECT * FROM product_variants').length, 3);
      db.close();
      await prepareAppDatabase(file);
      await prepareAppDatabase(file);
      final current = sqlite3.open(file.path);
      expect(hasCurrentAppDatabaseSchema(current), isTrue);
      current.close();
    },
  );
  test(
    'v13 issues remain unknown and survive additive migration and rollback',
    () async {
      final source = File('${dir.path}/v13');
      var old = sqlite3.open(source.path);
      for (final ddl in recognizedFreshV13Sql) {
        old.execute(ddl);
      }
      old.execute('PRAGMA user_version=13');
      old.execute(
        "INSERT INTO barcode_local_issues(barcode,installation_id,first_variant_id) VALUES('00123','old','variant')",
      );
      old.execute("INSERT INTO barcode_local_claims VALUES('00123','variant')");
      old.close();
      await expectLater(
        prepareAppDatabase(
          source,
          afterAlterForTesting: (_) => throw StateError('abort'),
        ),
        throwsStateError,
      );
      old = sqlite3.open(source.path);
      expect(hasRecognizedBarcodeSchema(old), isTrue);
      expect(
        old.select('SELECT * FROM barcode_local_issues').single['barcode'],
        '00123',
      );
      old.close();
      await prepareAppDatabase(source);
      await prepareAppDatabase(source);
      final migrated = sqlite3.open(source.path);
      addTearDown(migrated.close);
      expect(hasCurrentAppDatabaseSchema(migrated), isTrue);
      expect(
        migrated
            .select('SELECT generated_at_ms FROM barcode_local_issues')
            .single['generated_at_ms'],
        isNull,
      );
      expect(
        migrated
            .select('SELECT * FROM barcode_local_claims')
            .single['variant_id'],
        'variant',
      );
      expect(
        migrated.select('PRAGMA integrity_check').single.values.single,
        'ok',
      );
    },
  );
  test(
    'v14 migration preserves long reservations, pending intents, issue date and rollback',
    () async {
      final source = File('${dir.path}/v14');
      var old = sqlite3.open(source.path);
      for (final ddl in recognizedFreshV13Sql) {
        final replacement = recognizedBarcodeDateTables.entries
            .where(
              (e) =>
                  ddl.startsWith('CREATE TABLE "${e.key}" ') ||
                  ddl.startsWith('CREATE TABLE ${e.key} '),
            )
            .firstOrNull
            ?.value;
        old.execute(replacement ?? ddl);
      }
      old.execute('PRAGMA user_version=14');
      old.execute(
        "INSERT INTO barcode_local_blocks VALUES('old-block','tablet',1,1000,15)",
      );
      old.execute(
        "INSERT INTO barcode_requests(request_id,installation_id,kind) VALUES('pending','tablet','single')",
      );
      old.execute(
        "INSERT INTO barcode_local_issues(barcode,installation_id,generated_at_ms) VALUES('29000000000000000000000000000005','tablet',1796000000123)",
      );
      old.close();
      await expectLater(
        prepareAppDatabase(
          source,
          afterAlterForTesting: (_) => throw StateError('abort'),
        ),
        throwsStateError,
      );
      old = sqlite3.open(source.path);
      expect(hasRecognizedBarcodeDateSchema(old), isTrue);
      old.close();
      await prepareAppDatabase(source);
      await prepareAppDatabase(source);
      final current = sqlite3.open(source.path);
      addTearDown(current.close);
      expect(hasCurrentAppDatabaseSchema(current), isTrue);
      final block = current.select('SELECT * FROM barcode_local_blocks').single;
      expect(block['format_version'], 1);
      expect(block['next_value'], 15);
      expect(block['range_end'], 1000);
      expect(
        current
            .select('SELECT format_version FROM barcode_requests')
            .single['format_version'],
        1,
      );
      expect(
        current
            .select('SELECT generated_at_ms FROM barcode_local_issues')
            .single['generated_at_ms'],
        1796000000123,
      );
      expect(
        current
            .select('SELECT barcode FROM barcode_local_issues')
            .single['barcode'],
        '29000000000000000000000000000005',
      );
    },
  );
}
