import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/barcodes/barcode_consumption_fence.dart';
import 'package:pos_flutter/data/local/barcodes/drift_barcode_allocation_store.dart';
import 'package:pos_flutter/data/local/barcodes/drift_barcode_provenance_store.dart';
import 'package:pos_flutter/data/local/barcode_printing/drift_barcode_print_catalog.dart';
import 'package:pos_flutter/data/local/drift/drift_producto_projection_store.dart';
import 'package:pos_flutter/application/sync/payloads/producto_creado_payload.dart';
import 'package:pos_flutter/application/sync/projections/producto_projection_store.dart';
import 'package:pos_flutter/domain/articulos/barcode_source.dart';

void main() {
  late AppDatabase db;
  late Directory dir;
  late DriftBarcodeAllocationStore store;
  var now = DateTime.utc(2026, 12, 1, 10);
  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    dir = await Directory.systemTemp.createTemp('print-date-test-');
    now = DateTime.utc(2026, 12, 1, 10);
    store = DriftBarcodeAllocationStore(
      db: db,
      installationId: 'tablet',
      fence: BarcodeConsumptionFence(File('${dir.path}/fence')),
      now: () => now,
    );
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });
  Future<int?> date(String code) =>
      DriftBarcodeProvenanceStore(db).generatedAtMs(code);
  test(
    'standalone issue dated at consumption even when form is cancelled; next code never reused',
    () async {
      final code = await store.consumeStandalone();
      expect(await date(code), now.millisecondsSinceEpoch);
      now = now.add(const Duration(days: 2));
      final second = await store.consumeStandalone();
      expect(code, isNot(second));
      expect(
        await date(code),
        DateTime.utc(2026, 12, 1, 10).millisecondsSinceEpoch,
      );
      expect(await DriftBarcodePrintCatalog(db).read(), isEmpty);
      expect(await db.select(db.events).get(), isEmpty);
      expect(await db.select(db.eventRefs).get(), isEmpty);
    },
  );
  test(
    'online authoritative date survives latency and retry; no local arrival fallback',
    () async {
      final request = await store.createRequest('single');
      final issued = DateTime.utc(2026, 11, 27).millisecondsSinceEpoch;
      final response = <String, Object?>{
        'block_id': request,
        'installation_id': 'tablet',
        'kind': 'single',
        'range_start': '1',
        'range_end': '1',
        'barcode': serverBarcode(1),
        'generated_at_ms': issued,
      };
      final code = await store.acceptSingle(request, response);
      expect(await date(code), issued);
      now = now.add(const Duration(days: 10));
      await expectLater(
        store.acceptSingle(request, response),
        throwsStateError,
      );
      expect(await date(code), issued);
      final old = await store.createRequest('single');
      final unknown = await store.acceptSingle(old, {
        ...response,
        'block_id': old,
        'range_start': '2',
        'range_end': '2',
        'barcode': serverBarcode(2),
        'generated_at_ms': null,
      });
      expect(await date(unknown), isNull);
    },
  );
  test(
    'offline block reservation does not date issues; actual use is local clock',
    () async {
      final request = await store.createRequest('block');
      await store.acceptBlock(request, {
        'block_id': request,
        'installation_id': 'tablet',
        'kind': 'block',
        'range_start': '1',
        'range_end': '1000',
      });
      expect(
        await db.customSelect('SELECT * FROM barcode_local_issues').get(),
        isEmpty,
      );
      now = DateTime.utc(2026, 12, 4, 3, 5);
      final code = await store.consumeOffline();
      expect(await date(code), now.millisecondsSinceEpoch);
    },
  );
  test(
    'remote projection and bootstrap preserve date; editing metadata does not change issue',
    () async {
      final issued = DateTime.utc(2026, 11, 27).millisecondsSinceEpoch;
      const code = '29000000000000000000000000000001';
      await db.customStatement(
        "INSERT INTO products(id,name,sale_mode) VALUES('p','Café','unit')",
      );
      final projection = DriftProductoProjectionStore(
        productoDao: db.productoDao,
      );
      await projection.insertVariant(
        ProductoVarianteProjection(
          id: 'v',
          productoId: 'p',
          codigoBarras: code,
          barcodeSource: 'generated',
          barcodeGeneratedAtMs: issued,
          precioVentaMenor: 100,
          orden: 0,
          active: true,
          version: 1,
          createdEventId: 'e',
          lastEventId: 'e',
          lastServerSequence: 5,
        ),
      );
      expect(await date(code), issued);
      await db.customStatement(
        "UPDATE products SET name='Café editado' WHERE id='p'",
      );
      await db.customStatement(
        "UPDATE product_variants SET sale_price_minor=200,name='Mediano',name_key='mediano' WHERE id='v'",
      );
      final row = (await DriftBarcodePrintCatalog(db).read()).single;
      expect(row.generatedAtMs, issued);
      expect(row.accredited, isTrue);
      expect(row.code, code);
      final wire = {
        'variant_id': '00000000-0000-4000-8000-000000000001',
        'name': 'Prueba',
        'barcode': code,
        'barcode_source': 'generated',
        'barcode_generated_at_ms': issued,
        'sale_price_minor': 100,
        'sort_order': 0,
      };
      final payload = ProductoCreadoVariante.fromJson(
        wire,
        fieldName: 'variant',
      );
      expect(payload.toJson()['barcode_generated_at_ms'], issued);
      expect(payload.conOrden(2).barcodeGeneratedAtMs, issued);
      expect(
        ProductoCreadoVariante.fromJson({
          ...wire,
          'barcode_generated_at_ms': null,
        }, fieldName: 'variant').barcodeGeneratedAtMs,
        isNull,
      );
      expect(
        () => ProductoCreadoVariante.fromJson({
          ...wire,
          'barcode_source': 'manual',
        }, fieldName: 'variant'),
        throwsFormatException,
      );
      expect(
        () => ProductoCreadoVariante.fromJson({
          ...wire,
          'barcode_generated_at_ms': '123',
        }, fieldName: 'variant'),
        throwsFormatException,
      );
    },
  );
  test(
    'catalog only current active assignments and accredited generated sources, no side effects',
    () async {
      await db.customStatement(
        "INSERT INTO products(id,name,sale_mode) VALUES('p','Artículo','unit')",
      );
      final code = await store.consumeStandalone();
      await db.customStatement(
        "INSERT INTO product_variants(id,product_id,barcode,barcode_source,sale_price_minor,sort_order) VALUES('v','p',?,'generated',100,0)",
        [code],
      );
      final catalog = DriftBarcodePrintCatalog(db);
      expect((await catalog.read()).single.accredited, isTrue);
      await db.customStatement(
        "UPDATE product_variants SET barcode=NULL,barcode_source=NULL WHERE id='v'",
      );
      expect(await catalog.read(), isEmpty);
      expect(await date(code), isNotNull);
      final second = await store.consumeStandalone();
      await db.customStatement(
        "UPDATE product_variants SET barcode=?,barcode_source='generated',active=0 WHERE id='v'",
        [second],
      );
      expect(await catalog.read(), isEmpty);
      await db.customStatement(
        "UPDATE product_variants SET active=1 WHERE id='v'",
      );
      await db.customStatement("UPDATE products SET active=0 WHERE id='p'");
      expect(await catalog.read(), isEmpty);
      expect(await db.select(db.events).get(), isEmpty);
    },
  );
}
