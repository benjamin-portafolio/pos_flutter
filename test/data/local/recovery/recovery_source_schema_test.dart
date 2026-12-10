import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/recovery/recovery_json.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/drift/current_database_schema.dart';
import 'package:pos_flutter/data/local/drift/offer_pricing_schema.dart';
import 'package:pos_flutter/data/local/drift/recognized_schema_v8.dart';
import 'package:pos_flutter/data/local/drift/recognized_schema_v10.dart';
import 'package:pos_flutter/data/local/drift/recognized_schema_v11.dart';
import 'package:pos_flutter/data/local/drift/recognized_schema_v13.dart';
import 'package:pos_flutter/data/local/drift/recovery_revision_schema.dart';
import 'package:pos_flutter/data/local/drift/supplier_order_schema.dart';
import 'package:pos_flutter/data/local/drift/recognized_barcode_date_tables.dart';
import 'package:pos_flutter/data/local/drift/recognized_compact_barcode_sql.dart';
import 'package:sqlite3/sqlite3.dart' as sql;

// Uses only historical DDL and ephemeral databases; never opens a user database.
void main() {
  test('acredita las huellas v19 para recuperación del servidor', () async {
    final directory = await Directory.systemTemp.createTemp(
      'recovery-v19-schema-',
    );
    addTearDown(() => directory.delete(recursive: true));
    final signatures = <String, String>{};
    String signature(sql.Database raw) => sha256
        .convert(
          utf8.encode(
            recoveryCanonical(
              raw
                  .select(
                    "SELECT type,name,tbl_name,sql FROM sqlite_master WHERE sql IS NOT NULL AND name NOT LIKE 'sqlite_%' ORDER BY type,name",
                  )
                  .map((r) => Map<String, Object?>.from(r))
                  .toList(),
            ),
          ),
        )
        .toString();
    for (final route in ['v8', 'v10', 'v11', 'v12', 'v13', 'v14', 'v15']) {
      final file = File('${directory.path}/$route.sqlite');
      var raw = sql.sqlite3.open(file.path);
      if (route == 'v8') {
        for (final ddl in recognizedSchemaV8Sql) {
          raw.execute(ddl);
        }
        raw.execute('PRAGMA user_version=8');
      } else if (route == 'v10') {
        for (final ddl in [
          ...recognizedFreshV10Sql,
          ...offerPricingTriggers,
          ...recoveryRevisionTriggers,
        ]) {
          raw.execute(ddl);
        }
        raw.execute('INSERT INTO recovery_local_state(singleton) VALUES(1)');
        raw.execute('PRAGMA user_version=10');
      } else if (route == 'v11' || route == 'v12') {
        for (final ddl in [
          ...recognizedFreshV11Sql,
          ...offerPricingTriggers,
          ...recoveryRevisionTriggers,
          ...supplierOrderTriggers,
        ]) {
          raw.execute(
            route == 'v12' && ddl.startsWith('CREATE TABLE "cash_sessions"')
                ? ddl.replaceFirst(
                    '"device_id" TEXT NOT NULL',
                    '"shared_state" TEXT NULL, "device_id" TEXT NOT NULL',
                  )
                : ddl,
          );
        }
        raw.execute('INSERT INTO recovery_local_state(singleton) VALUES(1)');
        raw.execute('PRAGMA user_version=${route == 'v11' ? 11 : 12}');
      } else {
        for (final ddl in recognizedFreshV13Sql) {
          final dates = route != 'v13'
              ? recognizedBarcodeDateTables.entries
                    .where(
                      (e) =>
                          ddl.startsWith('CREATE TABLE "${e.key}" ') ||
                          ddl.startsWith('CREATE TABLE ${e.key} '),
                    )
                    .firstOrNull
                    ?.value
              : null;
          final compact = route == 'v15'
              ? recognizedCompactBarcodeSql.entries
                    .where(
                      (e) =>
                          ddl.startsWith('CREATE TABLE ${e.key} ') ||
                          ddl.startsWith('CREATE TRIGGER ${e.key} '),
                    )
                    .firstOrNull
                    ?.value
              : null;
          raw.execute(compact ?? dates ?? ddl);
        }
        raw.execute('INSERT INTO recovery_local_state(singleton) VALUES(1)');
        raw.execute('PRAGMA user_version=${route.substring(1)}');
      }
      raw.close();
      await prepareAppDatabase(file);
      raw = sql.sqlite3.open(file.path);
      expect(hasCurrentAppDatabaseSchema(raw), true, reason: route);
      expect(raw.select('PRAGMA foreign_key_check'), isEmpty);
      signatures['${route}_to_v19'] = signature(raw);
      raw.close();
    }
    final fresh = sql.sqlite3.openInMemory();
    final db = AppDatabase.forTesting(NativeDatabase.opened(fresh));
    try {
      await db.customSelect('SELECT 1').get();
      expect(db.schemaVersion, 19);
      expect(hasCurrentAppDatabaseSchema(fresh), true);
      signatures['v19_fresh'] = signature(fresh);
      // A changed physical schema must never inherit the accredited signature.
      fresh.execute('CREATE TABLE unrecognized_extension(id TEXT)');
      expect(signature(fresh), isNot(isIn(signatures.values)));
      expect(hasCurrentAppDatabaseSchema(fresh), false);
    } finally {
      await db.close();
    }
    final output = Platform.environment['POS_RECOVERY_SOURCE_SIGNATURES'];
    if (output != null) {
      await File(output).writeAsString(
        '${const JsonEncoder.withIndent('  ').convert(signatures)}\n',
      );
    }
    final expected = jsonDecode(
      await File(
        'test/fixtures/recovery_v19/source-signatures.json',
      ).readAsString(),
    );
    expect(signatures, expected);
  });
}
