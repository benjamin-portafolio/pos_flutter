import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/recovery/recovery_attempt_store.dart';
import 'package:pos_flutter/application/recovery/recovery_cancellation.dart';
import 'package:pos_flutter/application/recovery/recovery_json.dart';
import 'package:pos_flutter/application/recovery/recovery_transfer_service.dart';
import 'package:pos_flutter/application/recovery/recovery_transport.dart';

class _Transport implements RecoveryTransport {
  int writes = 0, reads = 0;
  late String digest;
  bool resumed = false;
  bool active = false;
  @override
  void close() {}
  @override
  Future<Map<String, Object?>> request(
    String method,
    String path, {
    List<int>? bytes,
    Map<String, String> headers = const {},
  }) async {
    if (method == 'POST') {
      writes++;
      throw TimeoutException('response lost');
    }
    reads++;
    final completed = resumed || reads >= 3;
    return {
      'recovery_id': 'session',
      'manifest_digest': digest,
      'revision': completed ? 194 : 193,
      'state': completed ? 'completed' : 'ready_to_commit',
      'validation_digest': 'validation',
      'operation': completed || (!active && writes == 0)
          ? null
          : {
              'kind': 'finalize',
              'status': 'running',
              'phase': 'loading_rows',
              'completed': 10,
              'total': 20,
              'unit': 'rows',
            },
      'receipt': completed ? {'dataset_id': 'one-dataset'} : null,
    };
  }
}

void main() {
  Future<RecoveryAttemptStore> fixture(Directory dir) async {
    final package = await Directory('${dir.path}/package').create();
    await File('${package.path}/manifest.json').writeAsString(
      recoveryCanonical({
        'format': 'pos-server-recovery/1',
        'package_id': 'fixture',
        'chunks': [],
      }),
    );
    final store = RecoveryAttemptStore(Directory('${dir.path}/attempt'));
    final service = RecoveryTransferService(store, pollInterval: Duration.zero);
    final value = await service.begin(
      mode: AppMode.serverSync,
      package: package,
      destination: Uri.parse('http://127.0.0.1:3000'),
      server: 'server',
      generation: 'generation',
      token: 'a' * 64,
    );
    await store.write({
      ...value,
      'state': 'ready_to_commit',
      'recovery_id': 'session',
    });
    return store;
  }

  test(
    'attaches to an active remote publication without repeating a POST',
    () async {
      final dir = await Directory.systemTemp.createTemp('recovery-progress-');
      addTearDown(() => dir.delete(recursive: true));
      final store = await fixture(dir);
      final transport = _Transport()
        ..active = true
        ..digest = (await store.read())!['manifest_digest'] as String;
      // First read reports an existing remote operation: attach without another POST.
      final result = await RecoveryTransferService(
        store,
        pollInterval: Duration.zero,
      ).run(transport, cancellation: RecoveryCancellation());
      expect(result['state'], 'completed');
      expect(transport.writes, 0);
      expect(result.containsKey('pending_operation'), false);
      expect(((await store.read())!['progress'] as Map)['receipt'], {
        'dataset_id': 'one-dataset',
      });
    },
  );
  test(
    'publication timeout polls and commits the receipt with one POST',
    () async {
      final dir = await Directory.systemTemp.createTemp('recovery-progress-');
      addTearDown(() => dir.delete(recursive: true));
      final store = await fixture(dir);
      final transport = _Transport()
        ..digest = (await store.read())!['manifest_digest'] as String;
      final result = await RecoveryTransferService(
        store,
        pollInterval: Duration.zero,
      ).run(transport, cancellation: RecoveryCancellation(), publish: true);
      expect(result['state'], 'completed');
      expect(transport.writes, 1);
      expect(result.containsKey('pending_operation'), false);
    },
  );
  test('closing and reopening a pending publication uses reads only', () async {
    final dir = await Directory.systemTemp.createTemp('recovery-progress-');
    addTearDown(() => dir.delete(recursive: true));
    final store = await fixture(dir);
    final initial = (await store.read())!;
    await store.write({
      ...initial,
      'pending_operation': {
        'kind': 'finalize',
        'status': 'running',
        'started_at': '2026-12-15T00:00:00Z',
      },
    });
    final transport = _Transport()
      ..digest = initial['manifest_digest'] as String
      ..resumed = true;
    final result = await RecoveryTransferService(
      store,
      pollInterval: Duration.zero,
    ).run(transport, cancellation: RecoveryCancellation());
    expect(result['state'], 'completed');
    expect(transport.writes, 0);
    expect(result.containsKey('pending_operation'), false);
  });
}
