import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:pos_flutter/application/barcodes/barcode_generation_service.dart';
import 'package:pos_flutter/application/barcodes/barcode_reservation_gateway.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/config/app_config_controller.dart';
import 'package:pos_flutter/application/sync/device_wifi_connectivity.dart';
import 'package:pos_flutter/data/local/barcodes/barcode_consumption_fence.dart';
import 'package:pos_flutter/data/local/barcodes/drift_barcode_allocation_store.dart';
import 'package:pos_flutter/data/local/barcodes/drift_barcode_provenance_store.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/domain/articulos/barcode_source.dart';

class _Wifi implements DeviceWifiConnectivity {
  bool connected = true;
  int checks = 0;
  final changes = StreamController<bool>.broadcast();
  @override
  Future<bool> isWifiConnected() async {
    checks++;
    return connected;
  }

  @override
  Stream<bool> get wifiConnectionChanges => changes.stream;
}

class _Remote implements BarcodeReservationGateway {
  int next = 1, calls = 0;
  bool loseResponse = false;
  bool legacy = false;
  final reservations = <String, Map<String, Object?>>{};
  @override
  Future<Map<String, Object?>> reserve(
    String id,
    String kind, {
    int formatVersion = 1,
  }) async {
    calls++;
    final result = reservations.putIfAbsent(id, () {
      final start = next;
      final format = legacy ? 1 : formatVersion;
      next += kind == 'block' ? barcodeBlockSize(format) : 1;
      return {
        'block_id': id,
        'installation_id': 'tablet',
        'kind': kind,
        if (!legacy) 'format_version': format,
        'range_start': '$start',
        'range_end': '${next - 1}',
        if (kind == 'single')
          'barcode': serverBarcode(start, formatVersion: format),
      };
    });
    if (loseResponse && kind == 'single') {
      loseResponse = false;
      throw TimeoutException('lost response');
    }
    return result;
  }
}

void main() {
  late AppDatabase db;
  late Directory dir;
  late DriftBarcodeAllocationStore store;
  late AppConfigController config;
  late _Wifi wifi;
  late _Remote remote;
  late BarcodeGenerationService service;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('barcode-generation-');
    db = AppDatabase.forTesting(NativeDatabase.memory());
    store = DriftBarcodeAllocationStore(
      db: db,
      installationId: 'tablet',
      fence: BarcodeConsumptionFence(File('${dir.path}/fence')),
    );
    config = AppConfigController(
      AppConfig.initial.copyWith(
        setupCompleted: true,
        mode: AppMode.serverSync,
      ),
    );
    wifi = _Wifi();
    remote = _Remote();
    service = BarcodeGenerationService(
      config: config,
      store: store,
      remote: remote,
      connectivity: wifi,
    );
  });
  tearDown(() async {
    await service.dispose();
    await wifi.changes.close();
    await config.dispose();
    await db.close();
    await dir.delete(recursive: true);
  });
  test(
    'an older server response stays intact until compact allocation is available',
    () async {
      remote.legacy = true;
      expect(await service.generate(), serverBarcode(1001));
      expect(remote.calls, 2);
      expect(await store.remaining(), 0);
      remote.legacy = false;
      expect(await service.generate(), serverBarcode(1102, formatVersion: 2));
      expect(await store.remaining(), 100);
      wifi.connected = false;
      expect(await service.generate(), serverBarcode(1002, formatVersion: 2));
      final old = await db
          .customSelect(
            'SELECT next_value,range_end FROM barcode_local_blocks WHERE format_version=1',
          )
          .getSingle();
      expect(old.read<int>('next_value'), old.read<int>('range_end') + 1);
    },
  );
  test(
    'resolves a durable v1 block before obtaining the first compact block',
    () async {
      final request = await store.createRequest('block');
      await db.customStatement(
        'UPDATE barcode_requests SET format_version=1 WHERE request_id=?',
        [request],
      );
      expect(await service.generate(), serverBarcode(1101, formatVersion: 2));
      expect(remote.calls, 3);
      expect(await store.pendingRequest('block'), isNull);
      expect(await store.remaining(), 100);
      expect(remote.reservations[request]!['format_version'], 1);
      wifi.connected = false;
      expect(await service.generate(), serverBarcode(1001, formatVersion: 2));
    },
  );
  test(
    'online reserves a single without spending offline block and coalesces double press',
    () async {
      final results = await Future.wait([
        service.generate(),
        service.generate(),
      ]);
      expect(results, [
        serverBarcode(101, formatVersion: 2),
        serverBarcode(101, formatVersion: 2),
      ]);
      expect(remote.calls, 2);
      expect(await store.remaining(), 100);
      expect(
        (await db.customSelect('SELECT * FROM barcode_local_issues').get())
            .length,
        1,
      );
    },
  );
  test(
    'offline consumes atomically; cancellation does not reuse a number',
    () async {
      await service.generate();
      wifi.connected = false;
      final first = await service.generate(), second = await service.generate();
      expect(
        [first, second],
        [
          serverBarcode(1, formatVersion: 2),
          serverBarcode(2, formatVersion: 2),
        ],
      );
      expect(remote.calls, 2);
      expect(await store.remaining(), 98);
      expect(
        await DriftBarcodeProvenanceStore(db).resolve(first, 'scanned'),
        'generated',
      );
    },
  );
  test(
    'offline with no block and known disconnected state performs no HTTP',
    () async {
      wifi.connected = false;
      await expectLater(service.generate(), throwsStateError);
      await expectLater(service.generate(), throwsStateError);
      expect(remote.calls, 0);
    },
  );
  test(
    'uncertain single stays pending; retry resolves same request without offline fallback',
    () async {
      remote.loseResponse = true;
      await expectLater(service.generate(), throwsA(isA<TimeoutException>()));
      expect(await store.remaining(), 100);
      final request = await store.pendingRequest('single');
      expect(request, isNotNull);
      await expectLater(service.generate(), throwsStateError);
      expect(remote.calls, 2);
      wifi.changes.add(true);
      await Future<void>.delayed(Duration.zero);
      expect(await service.generate(), serverBarcode(101, formatVersion: 2));
      expect(remote.next, 102);
      expect(await store.pendingRequest('single'), isNull);
      expect(await store.remaining(), 100);
    },
  );
  test('refills at 10 and accepts successive exclusive blocks', () async {
    await service.generate();
    wifi.connected = false;
    for (var i = 0; i < 90; i++) {
      await service.generate();
    }
    expect(await store.remaining(), 10);
    wifi.connected = true;
    await service.generate();
    expect(await store.remaining(), 110);
    expect(
      remote.reservations.values.where((b) => b['kind'] == 'block').length,
      2,
    );
  });
  test('exhausted block reports failure without network', () async {
    await service.generate();
    await db.customStatement(
      'UPDATE barcode_local_blocks SET next_value=range_end+1',
    );
    wifi.connected = false;
    await expectLater(service.generate(), throwsStateError);
    expect(remote.calls, 2);
  });
  test(
    'standalone is local, unique under concurrency and never checks connectivity',
    () async {
      config.update(
        AppConfig.initial.copyWith(
          setupCompleted: true,
          mode: AppMode.standalone,
        ),
      );
      final codes = await Future.wait(
        List.generate(20, (_) => store.consumeStandalone()),
      );
      expect(codes.toSet().length, 20);
      expect(codes.every((c) => RegExp(r'^29[0-9]{16}$').hasMatch(c)), isTrue);
      expect(await service.generate(), matches(RegExp(r'^29[0-9]{16}$')));
      expect(remote.calls, 0);
      expect(wifi.checks, 0);
      expect(await db.select(db.events).get(), isEmpty);
      expect(await db.select(db.eventRefs).get(), isEmpty);
    },
  );
  test(
    'restoring counters cannot rewind fence; clone and new installation cannot spend old block',
    () async {
      await service.generate();
      wifi.connected = false;
      expect(await service.generate(), serverBarcode(1, formatVersion: 2));
      await db.customStatement(
        'UPDATE barcode_local_blocks SET next_value=range_start',
      );
      expect(await service.generate(), serverBarcode(2, formatVersion: 2));
      final clone = DriftBarcodeAllocationStore(
        db: db,
        installationId: 'tablet',
        fence: BarcodeConsumptionFence(File('${dir.path}/clone')),
      );
      await expectLater(clone.consumeOffline(), throwsStateError);
      final reinstall = DriftBarcodeAllocationStore(
        db: db,
        installationId: 'new_tablet',
        fence: BarcodeConsumptionFence(File('${dir.path}/fence')),
      );
      await expectLater(reinstall.consumeOffline(), throwsStateError);
    },
  );
  test(
    'standalone old snapshot cannot rewind allocator; database clone gets a different namespace',
    () async {
      final first = await store.consumeStandalone();
      await db.customStatement(
        'UPDATE barcode_local_allocator SET next_value=1',
      );
      final second = await store.consumeStandalone();
      expect(first, isNot(second));
      expect(second.substring(14), '0002');
      final clone = DriftBarcodeAllocationStore(
        db: db,
        installationId: 'tablet',
        fence: BarcodeConsumptionFence(File('${dir.path}/clone')),
      );
      expect(
        (await clone.consumeStandalone()).substring(0, 14),
        isNot(first.substring(0, 14)),
      );
    },
  );
  test(
    'a crash after fence advance can waste a number but cannot emit it twice',
    () async {
      await service.generate();
      await db.customStatement(
        "CREATE TRIGGER fail_issue BEFORE INSERT ON barcode_local_issues BEGIN SELECT RAISE(ABORT,'crash'); END",
      );
      await expectLater(store.consumeOffline(), throwsA(anything));
      expect(
        (await db
                .customSelect('SELECT next_value FROM barcode_local_blocks')
                .getSingle())
            .read<int>('next_value'),
        1,
      );
      await db.customStatement('DROP TRIGGER fail_issue');
      expect(await store.consumeOffline(), serverBarcode(2, formatVersion: 2));
    },
  );
  test(
    'a completed single restored as pending is retired, never displayed twice',
    () async {
      await service.generate();
      await db.customStatement(
        "UPDATE barcode_requests SET completed=0 WHERE kind='single'",
      );
      await expectLater(service.generate(), throwsStateError);
      expect(await store.pendingRequest('single'), isNull);
      wifi.changes.add(true);
      await Future<void>.delayed(Duration.zero);
      expect(await service.generate(), serverBarcode(102, formatVersion: 2));
    },
  );
  test(
    'clone cannot replay a pending request or reauthorize an old block',
    () async {
      await service.generate();
      await db.customStatement(
        "UPDATE barcode_requests SET completed=0 WHERE kind='block'",
      );
      final clone = DriftBarcodeAllocationStore(
        db: db,
        installationId: 'tablet',
        fence: BarcodeConsumptionFence(File('${dir.path}/clone')),
      );
      expect(await clone.pendingRequest('block'), isNull);
      final response = remote.reservations.values.firstWhere(
        (b) => b['kind'] == 'block',
      );
      await expectLater(
        clone.acceptBlock(response['block_id'] as String, response),
        throwsStateError,
      );
    },
  );
  test(
    'invalid responses leave intent pending and do not insert ranges',
    () async {
      final request = await store.createRequest('block');
      await expectLater(
        store.acceptBlock(request, {
          'block_id': 'bad',
          'installation_id': 'foreign',
          'range_start': '1',
          'range_end': '1000',
          'kind': 'block',
        }),
        throwsFormatException,
      );
      expect(await store.pendingRequest('block'), request);
      expect(
        await db.customSelect('SELECT * FROM barcode_local_blocks').get(),
        isEmpty,
      );
    },
  );
  test(
    'source is registry based, manual changes lose generated, protected imports fail',
    () async {
      final code = await store.consumeStandalone();
      final p = DriftBarcodeProvenanceStore(db);
      expect(await p.resolve(code, 'manual'), 'generated');
      expect(
        await p.resolve(
          '00123',
          'manual',
          previousCode: code,
          previousSource: 'generated',
        ),
        'manual',
      );
      await expectLater(
        p.resolve(serverBarcode(42, formatVersion: 2), 'manual'),
        throwsStateError,
      );
      await expectLater(p.resolve('123', 'generated'), throwsStateError);
      expect(await p.resolve(null, 'generated'), isNull);
      final ledger =
          jsonDecode(await File('${dir.path}/fence').readAsString()) as Map;
      expect(ledger['watermarks'], isNotEmpty);
    },
  );
}
