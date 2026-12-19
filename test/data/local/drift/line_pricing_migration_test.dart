import 'package:pos_flutter/data/local/drift/recognized_schema_v10.dart';
import 'package:flutter/services.dart';
import 'package:pos_flutter/data/local/backup/database_snapshot_service.dart';
import 'package:pos_flutter/data/local/backup/database_restore_service.dart';
import 'package:pos_flutter/data/local/backup/database_state_reader.dart';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sqlite3/sqlite3.dart' as sql;
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/drift/current_database_schema.dart';
import 'package:pos_flutter/data/local/drift/offer_pricing_schema.dart';
import 'package:pos_flutter/application/sync/payloads/sale_item_snapshot.dart';
import 'package:pos_flutter/application/sync/projections/sale_item_projection.dart';
import 'offer_pricing_migration_test.dart' show seedV8;

void v20(File f) {
  final raw = sql.sqlite3.open(f.path);
  final ddl = jsonDecode(
    File('test/fixtures/line_pricing_v20/ddl.json').readAsStringSync(),
  );
  for (final s in ddl['ddl'] as List) {
    raw.execute(s as String);
  }
  raw.execute('PRAGMA user_version=20');
  raw.close();
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final mode in ['standalone', 'server_sync']) {
    test(
      'v8 conserva filas originales, refs y delivery $mode; segunda apertura',
      () async {
        final dir = await Directory.systemTemp.createTemp('line-v21-');
        addTearDown(() => dir.delete(recursive: true));
        final f = File('${dir.path}/db');
        seedV8(f);
        var raw = sql.sqlite3.open(f.path);
        if (mode == 'standalone') {
          raw.execute("UPDATE events SET delivery_status='not_required'");
          raw.execute('DELETE FROM event_refs');
        }
        final before = <String, List<Map<String, Object?>>>{};
        for (final t in raw.select(
          "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'",
        )) {
          final table = t['name'] as String;
          before[table] = raw
              .select('SELECT * FROM "$table"')
              .map((r) => Map<String, Object?>.from(r))
              .toList();
        }
        raw.close();
        await prepareAppDatabase(f);
        raw = sql.sqlite3.open(f.path);
        expect(hasCurrentAppDatabaseSchema(raw), true);
        for (final e in before.entries) {
          if (e.value.isEmpty) continue;
          final columns = e.value.first.keys.map((c) => '"$c"').join(',');
          expect(
            raw
                .select('SELECT $columns FROM "${e.key}"')
                .map((r) => Map<String, Object?>.from(r))
                .toList(),
            e.value,
            reason: e.key,
          );
        }
        expect(raw.select('PRAGMA foreign_key_check'), isEmpty);
        raw.close();
        final h = sha256.convert(f.readAsBytesSync());
        await prepareAppDatabase(f);
        expect(sha256.convert(f.readAsBytesSync()), h);
      },
    );
  }
  for (final fresh in [false, true]) {
    test(
      'v9 acreditada (${fresh ? 'fresh' : 'migrada'}) conserva y llega a v21',
      () async {
        final dir = await Directory.systemTemp.createTemp('line-v9-');
        addTearDown(() => dir.delete(recursive: true));
        final f = File('${dir.path}/db');
        if (!fresh) seedV8(f);
        final raw = sql.sqlite3.open(f.path);
        if (fresh) {
          for (final ddl in recognizedFreshV10Sql.where(
            (s) => !s.contains('recovery_local_state'),
          )) {
            raw.execute(ddl);
          }
        } else {
          for (final t in offerPricingColumns.entries) {
            for (final c in t.value.entries) {
              raw.execute(
                'ALTER TABLE ${t.key} ADD COLUMN ${c.key} ${c.value}',
              );
            }
          }
        }
        for (final ddl in offerPricingTriggers) {
          raw.execute(ddl);
        }
        raw.execute('PRAGMA user_version=9');
        expect(hasRecognizedOfferSchema(raw), true);
        raw.close();
        await prepareAppDatabase(f);
        final result = sql.sqlite3.open(f.path);
        expect(hasCurrentAppDatabaseSchema(result), true);
        expect(result.select('PRAGMA foreign_key_check'), isEmpty);
        result.close();
      },
    );
  }
  test('v20 fresh migra, rollback y desconocida preservan archivo', () async {
    final dir = await Directory.systemTemp.createTemp('line-v20-');
    addTearDown(() => dir.delete(recursive: true));
    final f = File('${dir.path}/db');
    v20(f);
    final original = sql.sqlite3.open(f.path);
    original.execute(
      "INSERT INTO recovery_local_state(singleton,data_revision) VALUES(1,321)",
    );
    original.execute(
      "INSERT INTO products(id,name) VALUES('p','Conservar v2')",
    );
    original.execute(
      "INSERT INTO product_variants(id,product_id,sale_price_minor,offer_price_minor,sort_order) VALUES('v','p',2500,2000,0)",
    );
    original.execute(
      "INSERT INTO sales(id,user_id,device_id,status,total_minor,created_at_local,updated_at_local,pricing_contract_version,pricing_mode) VALUES('s','u','d','confirmada',4000,100,101,2,'offer')",
    );
    original.execute(
      "INSERT INTO sale_items(id,sale_id,variant_id,product_name_snapshot,sale_mode_snapshot,quantity,unit_price_minor,standard_cost_minor_snapshot,total_minor,sort_order,price_snapshot_version,normal_price_minor_snapshot,offer_price_minor_snapshot,effective_price_source,price_selection,price_configuration_event_id) VALUES('l','s','v','Conservar v2','unit',2,2000,1000,4000,0,2,2500,2000,'offer','inherit','00000000-0000-4000-8000-000000000005')",
    );
    original.execute(
      "INSERT INTO sale_payments(id,sale_id,amount_minor,received_minor,change_minor,currency) VALUES('pay','s',4000,5000,1000,'MXN')",
    );
    original.execute(
      "INSERT INTO events(event_id,aggregate_type,aggregate_id,event_type,device_id,user_id,created_at_local,payload,delivery_status) VALUES('e','sale','s','venta_confirmada','d','u',100,'{\"preserved\":true}','pending')",
    );
    original.execute(
      "INSERT INTO event_refs(event_ref_id,event_id,ref_type,ref_id,relationship,source) VALUES('ref','e','sale','s','affects','local')",
    );
    final before = <String, List<Map<String, Object?>>>{
      for (final table in [
        'sales',
        'sale_items',
        'sale_payments',
        'events',
        'event_refs',
        'recovery_local_state',
      ])
        table: original
            .select('SELECT * FROM $table')
            .map((r) => Map<String, Object?>.from(r))
            .toList(),
    };
    original.close();
    final h = sha256.convert(f.readAsBytesSync());
    await expectLater(
      prepareAppDatabase(
        f,
        afterAlterForTesting: (_) => throw StateError('fault'),
      ),
      throwsStateError,
    );
    expect(sha256.convert(f.readAsBytesSync()), h);
    await prepareAppDatabase(f);
    final raw = sql.sqlite3.open(f.path);
    expect(hasCurrentAppDatabaseSchema(raw), true);
    for (final entry in before.entries) {
      final columns = entry.value.first.keys.map((key) => '"$key"').join(',');
      expect(
        raw
            .select('SELECT $columns FROM ${entry.key}')
            .map((r) => Map<String, Object?>.from(r))
            .toList(),
        entry.value,
        reason: entry.key,
      );
    }
    expect(raw.select('PRAGMA foreign_key_check'), isEmpty);
    raw.execute('CREATE TABLE unknown_extension(id TEXT)');
    raw.close();
    final unknown = sha256.convert(f.readAsBytesSync());
    await expectLater(prepareAppDatabase(f), throwsStateError);
    expect(sha256.convert(f.readAsBytesSync()), unknown);
  });
  test(
    'backup y restore v21 conservan manual y hash original, reapertura doble',
    () async {
      final dir = await Directory.systemTemp.createTemp('line-restore-');
      addTearDown(() => dir.delete(recursive: true));
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            (_) async => dir.path,
          );
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              null,
            ),
      );
      final db = AppDatabase.forTesting(
        NativeDatabase(await appDatabaseFile()),
      );
      await db.customStatement(
        "INSERT INTO products(id,name) VALUES ('00000000-0000-4000-8000-000000000011','Artículo')",
      );
      await db.customStatement(
        "INSERT INTO product_variants(id,product_id,sale_price_minor,sort_order) VALUES ('00000000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000011',2500,0)",
      );
      await db.customStatement(
        "INSERT INTO sales(id,user_id,device_id,total_minor,created_at_local,updated_at_local,pricing_contract_version,pricing_mode) VALUES ('sale','u','d',4600,1,1,3,'normal')",
      );
      final corpus = jsonDecode(
        File('contracts/line_pricing/v1.json').readAsStringSync(),
      );
      final c = (corpus['cases'] as List).firstWhere(
        (c) => c['id'] == 'V3-manual',
      );
      final snapshot = SaleItemSnapshot.fromJson(
        Map<String, Object?>.from(c['input'] as Map),
      );
      await db.saleDao.saveItem(
        SaleItemProjection(
          id: 'line',
          active: true,
          version: 1,
          createdEventId: 'e',
          lastEventId: 'e',
          lastServerSequence: null,
          saleId: 'sale',
          sortOrder: 0,
          snapshot: snapshot,
        ),
      );
      final backup = await DriftDatabaseSnapshotService(
        db: db,
        stateReader: DriftDatabaseStateReader(db: db),
      ).createSnapshot();
      addTearDown(() => backup.file.parent.delete(recursive: true));
      final h = sha256.convert(backup.file.readAsBytesSync()).toString();
      await DriftDatabaseRestoreService(
        db: db,
      ).restoreSnapshot(backup.file, sha256: h);
      expect(sha256.convert(backup.file.readAsBytesSync()).toString(), h);
      final file = await appDatabaseFile();
      await prepareAppDatabase(file);
      await prepareAppDatabase(file);
      final reopened = AppDatabase.forTesting(NativeDatabase(file));
      addTearDown(reopened.close);
      expect(
        (await reopened.saleDao.items('sale')).single.snapshot.toJson(),
        snapshot.toJson(),
      );
      expect(
        (await reopened.select(reopened.sales).getSingle())
            .pricingContractVersion,
        3,
      );
    },
  );
  test(
    'DAO v3 preserva evidencia y presencia; triggers rechazan escritura incoherente',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await db.customStatement(
        "INSERT INTO products(id,name) VALUES ('00000000-0000-4000-8000-000000000011','Artículo')",
      );
      await db.customStatement(
        "INSERT INTO product_variants(id,product_id,sale_price_minor,sort_order) VALUES ('00000000-0000-4000-8000-000000000004','00000000-0000-4000-8000-000000000011',2500,0)",
      );
      await db.customStatement(
        "INSERT INTO sales(id,user_id,device_id,total_minor,created_at_local,updated_at_local,pricing_contract_version,pricing_mode) VALUES ('sale','u','d',4600,1,1,3,'normal')",
      );
      final corpus = jsonDecode(
        File('contracts/line_pricing/v1.json').readAsStringSync(),
      );
      for (final id in [
        'V3-manual',
        'V3-helper-null',
        'V3-helper-string',
        'V3-normal',
        'V3-offer',
      ]) {
        final c = (corpus['cases'] as List).firstWhere((c) => c['id'] == id);
        final snapshot = SaleItemSnapshot.fromJson(
          Map<String, Object?>.from(c['input'] as Map),
        );
        await db.saleDao.saveItem(
          SaleItemProjection(
            id: 'line',
            active: true,
            version: 1,
            createdEventId: 'e',
            lastEventId: 'e',
            lastServerSequence: null,
            saleId: 'sale',
            sortOrder: 0,
            snapshot: snapshot,
          ),
        );
        expect(
          (await db.saleDao.items('sale')).single.snapshot.toJson(),
          snapshot.toJson(),
        );
      }
      await expectLater(
        db.customStatement(
          "UPDATE sale_items SET unit_price_minor=1 WHERE id='line'",
        ),
        throwsA(anything),
      );
      await expectLater(
        db.customStatement("UPDATE sales SET pricing_contract_version=4"),
        throwsA(anything),
      );
      await expectLater(
        db.customStatement(
          "UPDATE sale_items SET manual_price_metadata_json='{}'",
        ),
        throwsA(anything),
      );
    },
  );
}
