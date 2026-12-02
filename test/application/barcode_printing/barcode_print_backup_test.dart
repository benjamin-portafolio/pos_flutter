import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/backup/database_snapshot_service.dart';
import 'package:pos_flutter/data/local/backup/database_restore_service.dart';
import 'package:pos_flutter/data/local/backup/database_state_reader.dart';
import 'package:pos_flutter/data/local/barcodes/barcode_consumption_fence.dart';
import 'package:pos_flutter/data/local/barcodes/drift_barcode_allocation_store.dart';
import 'package:pos_flutter/data/local/barcodes/drift_barcode_provenance_store.dart';
import 'package:pos_flutter/data/local/barcode_printing/drift_barcode_print_catalog.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'real snapshot and journaled restore preserve known, unknown and unassigned issues',
    () async {
      final dir = await Directory.systemTemp.createTemp(
        'barcode-print-backup-',
      );
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel('plugins.flutter.io/path_provider'),
        (_) async => dir.path,
      );
      var db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(() async {
        await db.close();
        messenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          null,
        );
        await dir.delete(recursive: true);
      });
      final store = DriftBarcodeAllocationStore(
        db: db,
        installationId: 'tablet',
        fence: BarcodeConsumptionFence(File('${dir.path}/fence')),
        now: () => DateTime.utc(2026, 11, 27),
      );
      final code = await store.consumeStandalone();
      final cancelled = await store.consumeStandalone();
      await db.customStatement(
        "INSERT INTO products(id,name) VALUES('p','Respaldado')",
      );
      await db.customStatement(
        "INSERT INTO product_variants(id,product_id,barcode,barcode_source,barcode_generated_at_ms,sale_price_minor,sort_order) VALUES('v','p',?,'generated',?,100,0)",
        [code, DateTime.utc(2026, 11, 27).millisecondsSinceEpoch],
      );
      await db.customStatement(
        "INSERT INTO barcode_local_issues(barcode,installation_id) VALUES('00123','historical')",
      );
      final snap = await DriftDatabaseSnapshotService(
        db: db,
        stateReader: DriftDatabaseStateReader(db: db),
      ).createSnapshot();
      addTearDown(() => snap.file.parent.delete(recursive: true));
      await DriftDatabaseRestoreService(
        db: db,
      ).restoreSnapshot(snap.file, sha256: snap.sha256);
      db = AppDatabase.forTesting(NativeDatabase(await appDatabaseFile()));
      final row = (await DriftBarcodePrintCatalog(db).read()).single;
      expect(row.code, code);
      expect(
        row.generatedAtMs,
        DateTime.utc(2026, 11, 27).millisecondsSinceEpoch,
      );
      final provenance = DriftBarcodeProvenanceStore(db);
      expect(await provenance.generatedAtMs(cancelled), row.generatedAtMs);
      expect(await provenance.generatedAtMs('00123'), isNull);
      expect(
        (await db.customSelect('SELECT * FROM barcode_local_issues').get())
            .length,
        3,
      );
    },
  );
}
