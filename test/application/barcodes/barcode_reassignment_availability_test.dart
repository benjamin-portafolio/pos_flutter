import 'dart:io';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/sync/supplier_replenishment_availability.dart';
import 'package:pos_flutter/application/sync/sync_endpoint_config.dart';
import 'package:pos_flutter/data/local/barcodes/drift_barcode_provenance_store.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/sync/sync_capability_file_store.dart';
import '../../support/product_supplier_harness.dart';

void main() {
  test(
    'reasignación requiere receptor acreditado por endpoint; standalone no lee capacidades',
    () async {
      final h = ProductSupplierHarness(mode: AppMode.serverSync);
      final dir = await Directory.systemTemp.createTemp('barcode-capability-');
      addTearDown(() async {
        await h.dispose();
        await dir.delete(recursive: true);
      });
      await h.db
          .into(h.db.products)
          .insert(ProductsCompanion.insert(id: 'p', name: 'Origen'));
      await h.db
          .into(h.db.productVariants)
          .insert(
            ProductVariantsCompanion.insert(
              id: 'v',
              productId: 'p',
              active: const Value(false),
              barcode: const Value('001'),
              barcodeSource: const Value('scanned'),
              salePriceMinor: 100,
              sortOrder: 0,
            ),
          );
      final endpoint = SyncEndpointConfig(
        initialBaseUrl: 'http://localhost:1234',
      );
      final cache = SyncCapabilityFileStore(directoryProvider: () async => dir);
      final policy = SupplierReplenishmentAvailability(
        config: h.tracking.config,
        endpoint: endpoint,
        store: cache,
      );
      final provenance = DriftBarcodeProvenanceStore(
        h.db,
        requireReassignment: () => policy.requireCompatible(
          capability: 'barcode_reassignment_v1',
          operation: 'reasignar códigos',
        ),
      );
      await expectLater(provenance.resolve('001', 'scanned'), throwsStateError);
      expect(await provenance.resolve('002', 'scanned'), 'scanned');
      await cache.write(endpoint.baseUrl, ['barcode_reassignment_v1']);
      expect(await provenance.resolve('001', 'scanned'), 'scanned');
      endpoint.updateFromInput('http://localhost:5678');
      await expectLater(provenance.resolve('001', 'scanned'), throwsStateError);
      h.tracking.config.update(
        h.tracking.config.config.copyWith(mode: AppMode.standalone),
      );
      final offlinePolicy = SupplierReplenishmentAvailability(
        config: h.tracking.config,
        endpoint: endpoint,
        store: SyncCapabilityFileStore(
          directoryProvider: () async =>
              throw StateError('No leer capacidades'),
        ),
      );
      final offline = DriftBarcodeProvenanceStore(
        h.db,
        requireReassignment: () => offlinePolicy.requireCompatible(
          capability: 'barcode_reassignment_v1',
        ),
      );
      expect(await offline.resolve('001', 'scanned'), 'scanned');
      expect(await h.db.select(h.db.events).get(), isEmpty);
      expect(await h.db.select(h.db.eventRefs).get(), isEmpty);
      expect(
        (await h.db.select(h.db.productVariants).get()).single.active,
        isFalse,
      );
    },
  );
}
