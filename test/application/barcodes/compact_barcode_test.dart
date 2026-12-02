import 'dart:convert';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/domain/articulos/barcode_source.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/barcodes/barcode_consumption_fence.dart';
import 'package:pos_flutter/data/local/barcodes/drift_barcode_allocation_store.dart';

void main() {
  late AppDatabase db;
  late Directory dir;
  late File fence;
  late DriftBarcodeAllocationStore store;
  setUp(() async {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    dir = await Directory.systemTemp.createTemp('compact-code-');
    fence = File('${dir.path}/fence');
    store = DriftBarcodeAllocationStore(
      db: db,
      installationId: 'tablet',
      fence: BarcodeConsumptionFence(fence),
      now: () => DateTime.utc(2026, 12, 1),
    );
  });
  tearDown(() async {
    await db.close();
    await dir.delete(recursive: true);
  });
  Future<Map<String, Object?>> block(int start, int version) async {
    final request = await store.createRequest('block');
    final response = <String, Object?>{
      'block_id': request,
      'installation_id': 'tablet',
      'kind': 'block',
      'range_start': '$start',
      'range_end': '${start + barcodeBlockSize(version) - 1}',
      if (version == 2) 'format_version': 2,
    };
    await store.acceptBlock(request, response);
    return response;
  }

  test(
    '12 digits and 18 digits fit the domains and never reinterpret legacy text',
    () {
      expect(serverBarcode(1, formatVersion: 2), '290000000001');
      expect(serverBarcode(99999999, formatVersion: 2), '290099999999');
      expect(
        () => serverBarcode(100000000, formatVersion: 2),
        throwsStateError,
      );
      expect(serverBarcode(1), '29000000000000000000000000000001');
      expect(standaloneCompactBarcode('123456789012', 1), '291234567890120001');
      for (final code in [
        serverBarcode(1),
        serverBarcode(1, formatVersion: 2),
        standaloneCompactBarcode('123456789012', 1),
      ]) {
        expect(isReservedBarcode(code), isTrue);
      }
      expect(normalizeBarcodeSource('290000000001', null), 'unknown');
      expect(() => barcodeFormat(2.0), throwsFormatException);
    },
  );
  test(
    'new requests use v2; compact block retires old unused ranges without deleting issues',
    () async {
      final old = await block(1, 1);
      final legacy = await store.consumeOffline();
      expect(legacy, serverBarcode(1));
      final compact = await block(1001, 2);
      expect(await store.requestFormat(compact['block_id'] as String), 2);
      expect(await store.remaining(), 100);
      expect(
        await store.consumeOffline(),
        serverBarcode(1001, formatVersion: 2),
      );
      final state = jsonDecode(await fence.readAsString()) as Map;
      expect((state['watermarks'] as Map)[old['block_id']], 1001);
      expect(
        (await db
                .customSelect('SELECT count(*) AS n FROM barcode_local_issues')
                .getSingle())
            .read<int>('n'),
        2,
      );
      await db.customStatement(
        'UPDATE barcode_local_blocks SET next_value=range_start',
      );
      expect(
        await store.consumeOffline(),
        serverBarcode(1002, formatVersion: 2),
      );
    },
  );
  test(
    'an old pending single keeps v1 and its exact response across an upgrade',
    () async {
      final id = await store.createRequest('single');
      await db.customStatement(
        'UPDATE barcode_requests SET format_version=1 WHERE request_id=?',
        [id],
      );
      expect(await store.requestFormat(id), 1);
      final code = await store.acceptSingle(id, {
        'block_id': id,
        'installation_id': 'tablet',
        'kind': 'single',
        'range_start': '5',
        'range_end': '5',
        'barcode': serverBarcode(5),
        'generated_at_ms': 1796000000123,
      });
      expect(code, serverBarcode(5));
      final v2 = await store.createRequest('single');
      expect(
        await store.acceptSingle(v2, {
          'block_id': v2,
          'installation_id': 'tablet',
          'kind': 'single',
          'range_start': '1005',
          'range_end': '1005',
          'barcode': serverBarcode(1005, formatVersion: 2),
          'format_version': 2,
          'generated_at_ms': 1796000000124,
        }),
        hasLength(12),
      );
    },
  );
  test(
    'standalone rolls to another namespace after 9999 without rewriting old codes',
    () async {
      final first = await store.consumeStandalone();
      expect(first, hasLength(18));
      await db.customStatement(
        'UPDATE barcode_local_allocator SET next_value=9999',
      );
      final last = await store.consumeStandalone();
      expect(last.substring(14), '9999');
      expect(last.substring(0, 14), first.substring(0, 14));
      final next = await store.consumeStandalone();
      expect(next.substring(14), '0001');
      expect(next.substring(0, 14), isNot(first.substring(0, 14)));
      final count =
          (await db
                  .customSelect(
                    'SELECT count(*) AS n FROM barcode_local_issues',
                  )
                  .getSingle())
              .read<int>('n');
      expect(count, 3);
    },
  );
  test(
    'format aliases do not authorize an unissued short code and fresh clones cannot consume ranges',
    () async {
      await block(1, 2);
      final clone = DriftBarcodeAllocationStore(
        db: db,
        installationId: 'tablet',
        fence: BarcodeConsumptionFence(File('${dir.path}/clone')),
      );
      await expectLater(clone.consumeOffline(), throwsStateError);
      final id = await store.createRequest('block');
      await expectLater(
        store.acceptBlock(id, {
          'block_id': id,
          'installation_id': 'tablet',
          'kind': 'block',
          'range_start': '1001',
          'range_end': '2000',
          'format_version': 2,
        }),
        throwsFormatException,
      );
    },
  );
}
