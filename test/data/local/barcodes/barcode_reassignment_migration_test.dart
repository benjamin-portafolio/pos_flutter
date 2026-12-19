import '../../../support/historical_line_pricing_schema.dart';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/drift/barcode_schema.dart';
import 'package:pos_flutter/data/local/drift/current_database_schema.dart';
import 'package:pos_flutter/data/local/drift/offer_pricing_schema.dart';

void main() {
  test(
    'un propietario histórico no recupera un código de otra variante activa',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db.customStatement(
        "INSERT INTO products(id,name,sale_mode) VALUES('p','Historial','unit')",
      );
      await db.customStatement(
        "INSERT INTO product_variants(id,product_id,active,barcode,barcode_source,sale_price_minor,sort_order) VALUES('original','p',0,'001','manual',100,0)",
      );
      await db.customStatement(
        "INSERT INTO product_variants(id,product_id,barcode,barcode_source,sale_price_minor,sort_order) VALUES('second','p','001','manual',100,1)",
      );
      await db.customStatement(
        "UPDATE product_variants SET barcode='002' WHERE id='second'",
      );
      await db.customStatement(
        "INSERT INTO product_variants(id,product_id,barcode,barcode_source,sale_price_minor,sort_order) VALUES('third','p','001','manual',100,2)",
      );
      await expectLater(
        db.customStatement(
          "UPDATE product_variants SET barcode='001' WHERE id='second'",
        ),
        throwsA(anything),
      );
      await expectLater(
        db.customStatement(
          "UPDATE product_variants SET active=1 WHERE id='original'",
        ),
        throwsA(anything),
      );
      expect(
        (await db.select(db.productVariants).get())
            .singleWhere((v) => v.id == 'original')
            .active,
        isFalse,
      );
      expect(
        (await db
                .customSelect(
                  "SELECT 1 FROM barcode_local_claims WHERE barcode='001'",
                )
                .get())
            .length,
        3,
      );
    },
  );

  test(
    'v19 a v20 acredita huella completa, conserva datos y revierte interrupción',
    () async {
      final dir = await Directory.systemTemp.createTemp('barcode-v20-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/db');
      final fresh = AppDatabase.forTesting(NativeDatabase(file));
      await fresh.customSelect('SELECT 1 FROM products').get();
      await fresh.close();
      var db = sqlite3.open(file.path);
      removeLinePricingForHistoricalFixture(db);
      db.execute('DROP TRIGGER barcode_claim_insert');
      db.execute('DROP TRIGGER barcode_claim_update');
      for (final ddl in barcodeTriggers.where(
        (s) => s.startsWith('CREATE TRIGGER barcode_claim_'),
      )) {
        db.execute(ddl);
      }
      db.execute('PRAGMA user_version=19');
      db.execute(
        "INSERT INTO products(id,name,sale_mode) VALUES('p','Origen','unit')",
      );
      db.execute(
        "INSERT INTO product_variants(id,product_id,active,barcode,barcode_source,sale_price_minor,sort_order) VALUES('old','p',0,'7501014650012','scanned',100,0)",
      );
      final before = db
          .select("SELECT * FROM product_variants")
          .map((r) => Map.of(r))
          .toList();
      expect(hasRecognizedCustomerCardSchema(db), isTrue);
      db.close();
      await expectLater(
        prepareAppDatabase(
          file,
          afterAlterForTesting: (_) => throw StateError('interrupted'),
        ),
        throwsStateError,
      );
      db = sqlite3.open(file.path);
      expect(db.select('PRAGMA user_version').single.values.single, 19);
      expect(
        db.select('SELECT * FROM product_variants').map((r) => Map.of(r)),
        before,
      );
      db.close();
      await prepareAppDatabase(file);
      db = sqlite3.open(file.path);
      expect(hasCurrentAppDatabaseSchema(db), isTrue);
      expect(db.select('PRAGMA user_version').single.values.single, 21);
      expect(
        db.select('SELECT * FROM product_variants').map((r) => Map.of(r)),
        before,
      );
      db.execute(
        "INSERT INTO product_variants(id,product_id,barcode,barcode_source,sale_price_minor,sort_order) VALUES('new','p','7501014650012','scanned',100,1)",
      );
      expect(db.select('SELECT * FROM barcode_local_claims').length, 2);
      expect(
        db
            .select("SELECT active FROM product_variants WHERE id='old'")
            .single['active'],
        0,
      );
      db.execute('DROP TRIGGER barcode_claim_insert');
      db.execute(
        "CREATE TRIGGER barcode_claim_insert BEFORE INSERT ON product_variants BEGIN SELECT RAISE(ABORT,'unknown'); END",
      );
      db.close();
      final unknown = await file.readAsBytes();
      await expectLater(prepareAppDatabase(file), throwsStateError);
      expect(await file.readAsBytes(), unknown);
    },
  );
}
