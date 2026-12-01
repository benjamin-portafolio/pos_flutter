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
}
