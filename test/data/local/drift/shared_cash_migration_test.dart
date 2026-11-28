import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/recovery/recovery_json.dart';
import 'package:pos_flutter/data/local/drift/current_database_schema.dart';
import 'package:pos_flutter/data/local/drift/offer_pricing_schema.dart';
import 'package:pos_flutter/data/local/drift/recognized_schema_v11.dart';
import 'package:pos_flutter/data/local/drift/recovery_revision_schema.dart';
import 'package:pos_flutter/data/local/drift/supplier_order_schema.dart';
import 'package:sqlite3/sqlite3.dart';

void main() {
  for (final delivery in ['not_required', 'pending']) {
    test(
      'v11 acreditada -> v12 conserva caja, eventos, refs y rollback ($delivery)',
      () async {
        final dir = await Directory.systemTemp.createTemp('shared-cash-v11-');
        addTearDown(() => dir.delete(recursive: true));
        final file = File('${dir.path}/db.sqlite');
        var db = sqlite3.open(file.path);
        for (final ddl in [
          ...recognizedFreshV11Sql,
          ...offerPricingTriggers,
          ...recoveryRevisionTriggers,
          ...supplierOrderTriggers,
        ]) {
          db.execute(ddl);
        }
        db.execute('PRAGMA user_version=11');
        db.execute('INSERT INTO recovery_local_state(singleton) VALUES(1)');
        db.execute(
          "INSERT INTO cash_sessions(id,device_id,opened_by_user_id,status,opened_at_ms,opening_minor,created_event_id,last_event_id) VALUES('cash','tablet','user','open',1,2500,'event','event')",
        );
        db.execute(
          "INSERT INTO events(event_id,aggregate_type,aggregate_id,event_type,device_id,user_id,created_at_local,payload,delivery_status) VALUES('event','cash_session','cash','caja_abierta','tablet','user',1,'{}',?)",
          [delivery],
        );
        if (delivery == 'pending') {
          db.execute(
            "INSERT INTO event_refs(event_ref_id,event_id,ref_type,ref_id,relationship,source) VALUES('ref','event','cash_session','cash','affects','local_pending')",
          );
        }
        final before = db
            .select('SELECT * FROM cash_sessions')
            .map((r) => Map<String, Object?>.from(r))
            .toList();
        db.close();
        await expectLater(
          prepareAppDatabase(
            file,
            afterAlterForTesting: (_) => throw StateError('rollback'),
          ),
          throwsStateError,
        );
        db = sqlite3.open(file.path);
        expect(db.select('PRAGMA user_version').single.values.single, 11);
        expect(
          db
              .select('PRAGMA table_info(cash_sessions)')
              .any((c) => c['name'] == 'shared_state'),
          false,
        );
        db.close();
        await prepareAppDatabase(file);
        db = sqlite3.open(file.path);
        expect(hasCurrentAppDatabaseSchema(db), true);
        expect(
          db
              .select('SELECT * FROM cash_sessions')
              .map((r) => {for (final k in before.single.keys) k: r[k]})
              .toList(),
          before,
        );
        expect(
          db
              .select('SELECT delivery_status FROM events')
              .single['delivery_status'],
          delivery,
        );
        expect(
          db.select('SELECT count(*) AS n FROM event_refs').single['n'],
          delivery == 'pending' ? 1 : 0,
        );
        final signature = sha256
            .convert(
              utf8.encode(
                recoveryCanonical(
                  db
                      .select(
                        "SELECT type,name,tbl_name,sql FROM sqlite_master WHERE sql IS NOT NULL AND name NOT LIKE 'sqlite_%' ORDER BY type,name",
                      )
                      .map((r) => Map<String, Object?>.from(r))
                      .toList(),
                ),
              ),
            )
            .toString();
        await File(
          '/tmp/shared-cash-v12-from-v11-fingerprint.json',
        ).writeAsString(jsonEncode({'v11_fresh_migrated': signature}));
        db.close();
        final bytes = await file.readAsBytes();
        await prepareAppDatabase(file);
        expect(await file.readAsBytes(), bytes);
      },
    );
  }
}
