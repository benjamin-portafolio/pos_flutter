import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/sync/payloads/sale_item_snapshot.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/drift/offer_pricing_schema.dart';
import 'package:pos_flutter/data/local/drift/recognized_schema_v13.dart';
import 'package:pos_flutter/data/local/recovery/drift_recovery_source_binder.dart';
import 'package:pos_flutter/data/local/recovery/sync_installation_file_store.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;

import '../../../support/line_pricing_harness.dart';

void main() {
  for (final migrated in [false, true]) {
    test(
      'binding preserves v3 prices with ${migrated ? 'migrated' : 'fresh'} destination',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'binding-pricing-',
        );
        addTearDown(() => directory.delete(recursive: true));
        final staged = File('${directory.path}/baseline.sqlite');
        final source = LinePricingHarness(
          AppMode.serverSync,
          database: AppDatabase.forTesting(NativeDatabase(staged)),
        );
        await source.catalog();
        await source.seed(
          snapshot: SaleItemSnapshot.fromJson(
            object(linePricingCase('V3-manual')['input']),
          ),
        );
        final sales =
            (await source.db.customSelect('SELECT * FROM sales').get())
                .map((r) => r.data)
                .toList();
        final items =
            (await source.db.customSelect('SELECT * FROM sale_items').get())
                .map((r) => r.data)
                .toList();
        await source.db.close();
        await source.config.dispose();

        final local = File('${directory.path}/local.sqlite');
        if (migrated) {
          final raw = sqlite.sqlite3.open(local.path);
          try {
            for (final ddl in recognizedFreshV13Sql) {
              raw.execute(ddl);
            }
            raw.execute(
              'INSERT INTO recovery_local_state(singleton) VALUES(1)',
            );
            raw.execute('PRAGMA user_version=13');
          } finally {
            raw.close();
          }
          await prepareAppDatabase(local);
        }
        var db = AppDatabase.forTesting(NativeDatabase(local));
        addTearDown(() => db.close());
        await db.batch(
          (batch) => batch.insertAllOnConflictUpdate(
            db.units,
            AppDatabase.inventoryUnitSeed,
          ),
        );
        final installation = Directory('${directory.path}/installation');
        await DriftRecoverySourceBinder(
          db: db,
          directory: installation,
          mode: () => AppMode.serverSync,
        ).installEmpty(
          endpoint: 'http://127.0.0.1:3000',
          staged: {
            'database_path': staged.path,
            'binding': {
              'server_instance_id': pricingId(100),
              'generation_id': pricingId(101),
              'dataset_id': pricingId(102),
              'device_id': pricingId(103),
              'token': 'a' * 64,
            },
          },
        );
        await db.close();
        db = AppDatabase.forTesting(NativeDatabase(local));
        expect(
          (await db.customSelect('SELECT * FROM sales').get())
              .map((r) => r.data)
              .toList(),
          sales,
        );
        expect(
          (await db.customSelect('SELECT * FROM sale_items').get())
              .map((r) => r.data)
              .toList(),
          items,
        );
        expect(
          await db.customSelect('PRAGMA foreign_key_check').get(),
          isEmpty,
        );
        expect(
          (await SyncInstallationFileStore(installation).read())!['phase'],
          'needs_pull',
        );
      },
    );
  }
}
