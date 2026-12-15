import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/recovery/recovery_operation_monitor.dart';
import 'package:pos_flutter/application/recovery/recovery_cancellation.dart';
import 'package:pos_flutter/application/recovery/recovery_transport.dart';

void main() {
  const monitor = RecoveryOperationMonitor(interval: Duration.zero);
  test('shows progress before a slow POST finishes', () async {
    final post = Completer<Map<String, Object?>>();
    var writes = 0, reads = 0;
    final result = await monitor.wait(
      kind: 'validate',
      cancellation: RecoveryCancellation(),
      submit: () {
        writes++;
        return post.future;
      },
      onConnection: (_) async {},
      progress: () async {
        reads++;
        if (reads == 3) post.complete({'state': 'ready_to_commit'});
        return {
          'state': 'validating',
          'operation': {'status': 'running'},
        };
      },
    );
    expect(result['state'], 'ready_to_commit');
    expect(reads, 3);
    expect(writes, 1);
  });
  for (final kind in ['validate', 'finalize']) {
    test(
      '$kind timeout polls until confirmed without repeating the POST',
      () async {
        var writes = 0, reads = 0;
        final connection = <bool>[];
        final result = await monitor.wait(
          kind: kind,
          cancellation: RecoveryCancellation(),
          submit: () async {
            writes++;
            throw TimeoutException('lost response');
          },
          onConnection: (value) async {
            connection.add(value);
          },
          progress: () async {
            reads++;
            if (reads == 1) {
              throw const SocketException('offline');
            }
            if (reads == 2) {
              return {
                'state': 'validating',
                'operation': {'status': 'running'},
              };
            }
            return {
              'state': kind == 'validate' ? 'ready_to_commit' : 'completed',
              'receipt': {'dataset_id': 'same-dataset'},
            };
          },
        );
        expect(writes, 1);
        expect(reads, 3);
        expect(connection, contains(true));
        expect(
          result['state'],
          kind == 'validate' ? 'ready_to_commit' : 'completed',
        );
      },
    );
  }
  test('reopening only reads the existing publication', () async {
    var reads = 0;
    final result = await monitor.wait(
      kind: 'finalize',
      cancellation: RecoveryCancellation(),
      onConnection: (_) async {},
      progress: () async {
        reads++;
        return reads == 1
            ? {
                'state': 'ready_to_commit',
                'operation': {'kind': 'finalize', 'status': 'running'},
              }
            : {'state': 'completed'};
      },
    );
    expect(result['state'], 'completed');
    expect(reads, 2);
  });
  test(
    'a server restart requires review instead of inventing success',
    () async {
      await expectLater(
        monitor.wait(
          kind: 'finalize',
          cancellation: RecoveryCancellation(),
          onConnection: (_) async {},
          progress: () async => {'state': 'ready_to_commit'},
        ),
        throwsA(isA<RecoveryOperationUnconfirmed>()),
      );
    },
  );
  test('real rejection remains an error', () async {
    await expectLater(
      monitor.wait(
        kind: 'validate',
        cancellation: RecoveryCancellation(),
        onConnection: (_) async {},
        submit: () async =>
            throw RecoveryTransportFailure(422, 'invalid_event_payload'),
        progress: () async => {'state': 'validating'},
      ),
      throwsA(isA<RecoveryTransportFailure>()),
    );
  });
  test('a failure read after a lost response remains an error', () async {
    await expectLater(
      monitor.wait(
        kind: 'finalize',
        cancellation: RecoveryCancellation(),
        onConnection: (_) async {},
        submit: () async => throw const RecoveryConnectionInterrupted(),
        progress: () async => {
          'state': 'ready_to_commit',
          'operation': {
            'kind': 'finalize',
            'status': 'failed',
            'error': {'status': 422, 'code': 'validation_integrity'},
          },
        },
      ),
      throwsA(
        isA<RecoveryTransportFailure>().having(
          (e) => e.code,
          'code',
          'validation_integrity',
        ),
      ),
    );
  });
  test('leaving stops polling without issuing another write', () async {
    final cancellation = RecoveryCancellation();
    var writes = 0;
    await expectLater(
      monitor.wait(
        kind: 'finalize',
        cancellation: cancellation,
        submit: () {
          writes++;
          return Completer<Map<String, Object?>>().future;
        },
        onConnection: (_) async {},
        progress: () async {
          cancellation.cancel();
          return {
            'state': 'ready_to_commit',
            'operation': {'status': 'running'},
          };
        },
      ),
      throwsA(isA<RecoveryCancelled>()),
    );
    expect(writes, 1);
  });
}
