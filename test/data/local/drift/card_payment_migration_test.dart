import 'dart:io';
import 'dart:convert';
import 'package:sqlite3/sqlite3.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:crypto/crypto.dart';
import 'package:pos_flutter/data/local/drift/offer_pricing_schema.dart';
import 'package:pos_flutter/data/local/drift/current_database_schema.dart';

void main() {
  test(
    'v21 con ventas conserva pagos, rollback y reapertura; desconocidas intactas',
    () async {
      final dir = await Directory.systemTemp.createTemp('card-migration-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/db');
      var db = sqlite3.open(file.path);
      final ddl = jsonDecode(
        File('test/fixtures/card_payment_v21/ddl.json').readAsStringSync(),
      );
      for (final sql in ddl['ddl'] as List) {
        db.execute(sql as String);
      }
      db.execute('PRAGMA user_version=21');
      db.execute('INSERT INTO recovery_local_state(singleton) VALUES(1)');
      db.execute(
        "INSERT INTO sales(id,user_id,device_id,status,total_minor,created_at_local,updated_at_local) VALUES('s','u','d','confirmada',10000,1,1)",
      );
      db.execute(
        "INSERT INTO sale_payments(id,sale_id,amount_minor,received_minor,change_minor,currency,method) VALUES('p','s',10000,10000,0,'MXN','transfer')",
      );
      final before = Map<String, Object?>.from(
        db.select('SELECT * FROM sale_payments').single,
      );
      expect(hasRecognizedLinePricingSchema(db), true);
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
      final after =
          Map<String, Object?>.from(
              db.select('SELECT * FROM sale_payments').single,
            )
            ..remove('card_payment_json')
            ..remove('cash_rounding_minor');
      expect(after, before);
      expect(db.select('PRAGMA foreign_key_check'), isEmpty);
      db.execute('CREATE TABLE unknown_extension(id TEXT)');
      db.close();
      final unknown = sha256.convert(file.readAsBytesSync());
      await expectLater(prepareAppDatabase(file), throwsStateError);
      expect(sha256.convert(file.readAsBytesSync()), unknown);
    },
  );
}
