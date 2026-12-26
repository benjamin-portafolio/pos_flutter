import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart';
import 'package:pos_flutter/data/local/drift/card_payment_schema.dart';
import 'package:pos_flutter/data/local/drift/cash_rounding_schema.dart';
import 'package:pos_flutter/data/local/drift/current_database_schema.dart';
import 'package:pos_flutter/data/local/drift/offer_pricing_schema.dart';

void main() {
  test(
    'v22 acreditada: rollback, conservación, reapertura y rechazo de huella desconocida',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'cash-rounding-migration-',
      );
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/db');
      var db = sqlite3.open(file.path);
      final fixture = jsonDecode(
        File('test/fixtures/cash_rounding_v22.json').readAsStringSync(),
      );
      for (final sql in fixture['ddl'] as List) {
        db.execute(sql as String);
      }
      db.execute('PRAGMA user_version=22');
      db.execute('INSERT INTO recovery_local_state(singleton) VALUES(1)');
      db.execute(
        "INSERT INTO sales(id,user_id,device_id,status,total_minor,created_at_local,updated_at_local) VALUES('s','u','d','confirmada',12570,1,1)",
      );
      db.execute(
        "INSERT INTO sale_payments(id,sale_id,amount_minor,received_minor,change_minor,currency) VALUES('p','s',12570,20000,7430,'MXN')",
      );
      expect(hasRecognizedCardPaymentSchema(db), true);
      final before = Map<String, Object?>.from(
        db.select('SELECT * FROM sale_payments').single,
      );
      db.close();
      final hash = sha256.convert(file.readAsBytesSync());
      await expectLater(
        prepareAppDatabase(
          file,
          afterAlterForTesting: (_) => throw StateError('fault'),
        ),
        throwsStateError,
      );
      expect(sha256.convert(file.readAsBytesSync()), hash);
      await prepareAppDatabase(file);
      await prepareAppDatabase(file);
      db = sqlite3.open(file.path);
      expect(hasCurrentAppDatabaseSchema(db), true);
      expect(hasRecognizedCashRoundingSchema(db), true);
      final after = Map<String, Object?>.from(
        db.select('SELECT * FROM sale_payments').single,
      )..remove('cash_rounding_minor');
      expect(after, before);
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
      db.execute(
        "UPDATE sale_payments SET cash_rounding_minor=30, change_minor=7400 WHERE id='p'",
      );
      expect(
        () => db.execute(
          "UPDATE sale_payments SET cash_rounding_minor=29 WHERE id='p'",
        ),
        throwsA(isA<SqliteException>()),
      );
      db.execute('CREATE TABLE unknown_extension(id TEXT)');
      db.close();
      final unknown = sha256.convert(file.readAsBytesSync());
      await expectLater(prepareAppDatabase(file), throwsStateError);
      expect(sha256.convert(file.readAsBytesSync()), unknown);
    },
  );
}
