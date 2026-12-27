import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/device_names/contracts/device_profile.dart';
import 'package:pos_flutter/application/device_names/device_names_publisher.dart';
import 'package:pos_flutter/application/device_names/device_names_response.dart';
import 'package:pos_flutter/application/device_names/device_names_target.dart';
import 'package:pos_flutter/application/device_names/device_names_service.dart';
import 'package:pos_flutter/data/local/device_names/file_device_directory_repository.dart';
import '../../support/device_names/fixture.dart' as f;

void main() {
  late Directory dir;
  late DeviceNamesService service;
  late FileDeviceDirectoryRepository cache;
  DeviceNamesTarget? target;
  DeviceNamesPublisher publisher(f.Transport transport) => DeviceNamesPublisher(
    service: service,
    transport: transport,
    directory: cache,
    target: () => target,
    invalidateCapability: () async {
      target = null;
    },
    retryEnabled: false,
  );
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pos-names-publisher-');
    service = f.service(dir);
    cache = FileDeviceDirectoryRepository(dir);
    target = f.target();
    await service.load();
  });
  tearDown(() async {
    await dir.delete(recursive: true);
  });
  test(
    'no valid file preserves identity and diagnostics; authorized GET recovers number',
    () async {
      final identity = File('${dir.path}/device_identity.txt');
      await identity.writeAsString(f.localId, flush: true);
      final main = File('${dir.path}/device_names.v1.json');
      for (final suffix in ['', '.next', '.last-valid']) {
        await File(
          '${main.path}$suffix',
        ).writeAsString('broken$suffix', flush: true);
      }
      service = f.service(dir);
      final before = await service.read();
      expect(before.state.localDeviceId, f.localId);
      expect(
        before.state.toJson()['local_warning'],
        'local_alias_unrecoverable',
      );
      final diagnostics = dir
          .listSync()
          .whereType<File>()
          .where((f) => f.path.contains('.corrupt-'))
          .toList();
      expect(diagnostics, hasLength(3));
      expect(
        await Future.wait(diagnostics.map((f) => f.readAsString())),
        unorderedEquals(['broken', 'broken.next', 'broken.last-valid']),
      );
      final transport = f.Transport((t, method, path, body) async {
        expect(
          method,
          'GET',
          reason: 'Existing authorized profile must not re-register',
        );
        expect(t.deviceId, f.effectiveId);
        if (path.endsWith('/self')) {
          return DeviceNamesResponse(
            200,
            f.profile(sequence: '19', revision: '27').toJson(),
          );
        }
        return f.page([
          f.profile(sequence: '19', revision: '27'),
        ], revision: '27');
      });
      final p = publisher(transport);
      await p.synchronize();
      final recovered = await service.read();
      expect(recovered.confirmedProfile!.modelSequence, '19');
      expect(recovered.confirmedProfile!.profileRevision, '27');
      expect(recovered.state.localDeviceId, f.localId);
      expect(await identity.readAsString(), f.localId);
      expect(transport.calls.first['path'], '/sync/devices/self');
      await p.dispose();
    },
  );
  test('failure persisting sent prevents HTTP mutation', () async {
    await service.personalize('pending');
    service = f.service(
      dir,
      cut: (boundary) async {
        if (boundary != 'staged') return;
        final stage =
            jsonDecode(
                  await File(
                    '${dir.path}/device_names.v1.json.next',
                  ).readAsString(),
                )
                as Map;
        final queue = stage['queue'] as List;
        if (queue.isNotEmpty && (queue.single as Map)['state'] == 'sent') {
          throw const FileSystemException('sent write failure');
        }
      },
    );
    final transport = f.Transport((t, method, path, body) async {
      expect(method, 'GET');
      return DeviceNamesResponse(200, f.profile().toJson());
    });
    final p = publisher(transport);
    // Error handling can also fail to persist; neither path may mutate HTTP.
    try {
      await p.synchronize();
    } on FileSystemException {
      /* expected storage failure */
    }
    expect(transport.calls.where((call) => call['method'] != 'GET'), isEmpty);
    expect(
      (await service.repository.read())!.intent!['custom_name'],
      'pending',
    );
    await p.dispose();
  });
  test(
    '429 retry preserves body; auth failure suspends across restart',
    () async {
      await service.personalize('Pending');
      var attempts = 0;
      final transport = f.Transport((t, m, path, body) async {
        if (m == 'GET' && path.endsWith('/self')) {
          return DeviceNamesResponse(200, f.profile().toJson());
        }
        if (m == 'PATCH') {
          attempts++;
          if (attempts == 1) {
            return f.error(
              'overloaded',
              status: 429,
              request: body!['request_id'] as String,
            );
          }
          return f.ack(body!, f.profile(alias: 'Pending', revision: '2'));
        }
        return f.page([
          f.profile(alias: 'Pending', revision: '2'),
        ], revision: '2');
      });
      final p = publisher(transport);
      await p.synchronize();
      final sent = (await service.read()).state.request!;
      await p.synchronize();
      expect(attempts, 2);
      expect(
        transport.calls
            .where((v) => v['method'] == 'PATCH')
            .map((v) => v['body'])
            .toList(),
        [sent.body, sent.body],
      );
      await service.personalize('Blocked');
      await p.dispose();
      final denied = publisher(
        f.Transport((t, m, path, body) async {
          if (m == 'GET' && path.endsWith('/self')) {
            return DeviceNamesResponse(
              200,
              f.profile(alias: 'Pending', revision: '2').toJson(),
            );
          }
          return f.error(
            'invalid_binding',
            status: 403,
            request: body!['request_id'] as String,
          );
        }),
      );
      await denied.synchronize();
      await denied.dispose();
      service = f.service(dir);
      await service.load();
      final noCalls = f.Transport(
        (t, m, path, body) async => throw StateError('must stay suspended'),
      );
      await publisher(noCalls).synchronize();
      expect(noCalls.calls, isEmpty);
      expect((await service.read()).displayName, 'Blocked');
    },
  );

  test(
    'registration ACK preserves latest offline intention and sends it after registration',
    () async {
      await service.personalize('B');
      DeviceProfile? remote;
      final transport = f.Transport((t, m, path, body) async {
        expect(t.deviceId, f.effectiveId);
        if (m == 'GET' && path.endsWith('/self')) {
          return f.error('profile_not_found', status: 404);
        }
        if (m == 'POST') {
          expect(body!.containsKey('custom_name'), false);
          remote = f.profile();
          return f.ack(body, remote!);
        }
        if (m == 'PATCH') {
          expect(body!['custom_name'], 'B');
          remote = f.profile(alias: 'B', revision: '2');
          return f.ack(body, remote!);
        }
        return f.page([remote!], revision: '2');
      });
      await publisher(transport).synchronize();
      final own = await service.read();
      expect(own.displayName, 'B');
      expect(own.pending, false);
      expect(own.confirmedProfile!.modelSequence, '1');
    },
  );
  test(
    'A sent is durable before HTTP; late ACK A never clears B; B uses A base',
    () async {
      final entered = Completer<void>(),
          answer = Completer<DeviceNamesResponse>();
      var remote = f.profile(revision: '7');
      await service.personalize('A');
      final transport = f.Transport((t, m, path, body) async {
        if (m == 'GET' && path.endsWith('/self')) {
          return DeviceNamesResponse(200, remote.toJson());
        }
        if (m == 'PATCH' && body!['custom_name'] == 'A') {
          final disk = (await f.service(dir).read()).state;
          expect(disk.request!.state, 'sent');
          expect(disk.request!.body, body);
          entered.complete();
          return answer.future;
        }
        if (m == 'PATCH') {
          expect(body!['custom_name'], 'B');
          expect(body['expected_profile_revision'], '8');
          remote = f.profile(alias: 'B', revision: '9');
          return f.ack(body, remote);
        }
        return f.page([remote], revision: '9');
      });
      final p = publisher(transport);
      final running = p.synchronize();
      await entered.future;
      await service.personalize('B');
      final first = transport.calls.last['body'] as Map<String, Object?>;
      answer.complete(f.ack(first, f.profile(alias: 'A', revision: '8')));
      await running;
      final own = await service.read();
      expect(own.displayName, 'B');
      expect(own.pending, false);
      expect(own.confirmedProfile!.profileRevision, '9');
    },
  );
  test(
    'lost response plus restart replays exactly same request/body',
    () async {
      await service.personalize('A');
      Map<String, Object?>? sent;
      var remote = f.profile();
      final first = publisher(
        f.Transport((t, m, path, body) async {
          if (m == 'GET') return DeviceNamesResponse(200, remote.toJson());
          sent = body;
          remote = f.profile(alias: 'A', revision: '2');
          throw const SocketException('response lost after commit');
        }),
      );
      await first.synchronize();
      await first.dispose();
      service = f.service(dir);
      await service.load();
      final second = publisher(
        f.Transport((t, m, path, body) async {
          if (m == 'GET' && path.endsWith('/self')) {
            return DeviceNamesResponse(200, remote.toJson());
          }
          if (m == 'PATCH') {
            expect(body, sent);
            return f.ack(body!, remote);
          }
          return f.page([remote], revision: '2');
        }),
      );
      await second.synchronize();
      expect((await service.read()).pending, false);
    },
  );
  test(
    'register response lost, restart reads self then replays immutable register',
    () async {
      Map<String, Object?>? sent;
      var exists = false;
      final transport = f.Transport((t, m, path, body) async {
        if (m == 'GET' && path.endsWith('/self')) {
          return exists
              ? DeviceNamesResponse(200, f.profile().toJson())
              : f.error('profile_not_found', status: 404);
        }
        if (m == 'POST') {
          sent = body;
          exists = true;
          throw const SocketException('lost');
        }
        return f.page([f.profile()]);
      });
      final first = publisher(transport);
      await first.synchronize();
      await first.dispose();
      service = f.service(dir);
      await service.load();
      final next = publisher(
        f.Transport((t, m, path, body) async {
          if (m == 'GET' && path.endsWith('/self')) {
            return DeviceNamesResponse(200, f.profile().toJson());
          }
          if (m == 'POST') {
            expect(body, sent);
            return f.ack(body!, f.profile());
          }
          return f.page([f.profile()]);
        }),
      );
      await next.synchronize();
      expect((await service.read()).state.request, isNull);
    },
  );
  test(
    'conflict rereads, rebases at most once, preserves unresolved alias',
    () async {
      await service.personalize('Local');
      var gets = 0, patches = 0;
      final p = publisher(
        f.Transport((t, m, path, body) async {
          if (m == 'GET' && path.endsWith('/self')) {
            gets++;
            return DeviceNamesResponse(
              200,
              f.profile(alias: 'Other', revision: '$gets').toJson(),
            );
          }
          if (m == 'PATCH') {
            patches++;
            return f.error(
              'revision_conflict',
              request: body!['request_id'] as String,
            );
          }
          return f.page([f.profile()], revision: '3');
        }),
      );
      await p.synchronize();
      expect(patches, 2);
      expect(gets, 3);
      final own = await service.read();
      expect(own.displayName, 'Local');
      expect(own.pending, true);
      expect(own.problem, 'revision_conflict');
      await p.synchronize();
      expect(patches, 2);
    },
  );
  for (final change in ['endpoint', 'generation', 'identity', 'mode', 'gate']) {
    test(
      'late ACK is discarded after $change and does not confirm local intent',
      () async {
        final entered = Completer<void>(),
            answer = Completer<DeviceNamesResponse>();
        await service.personalize('A');
        final transport = f.Transport((t, m, path, body) async {
          if (m == 'GET') return DeviceNamesResponse(200, f.profile().toJson());
          entered.complete();
          return answer.future;
        });
        final p = publisher(transport);
        final running = p.synchronize();
        await entered.future;
        if (change == 'mode' || change == 'gate') {
          target = null;
        } else {
          target = f.target(
            epoch: 2,
            deviceId: change == 'identity' ? 'new-id' : f.effectiveId,
            endpoint: change == 'endpoint'
                ? 'http://new-server:1234'
                : 'http://localhost:1234',
          );
        }
        answer.complete(
          f.ack(
            transport.calls.last['body'] as Map<String, Object?>,
            f.profile(alias: 'A', revision: '2'),
          ),
        );
        await running;
        final own = await service.read();
        expect(own.pending, true);
        expect(own.confirmedProfile!.profileRevision, '1');
        expect(own.state.request!.state, 'sent');
      },
    );
  }
  test(
    'uncorrelated request/revision/identity errors never consume sent request',
    () async {
      await service.personalize('A');
      final p = publisher(
        f.Transport((t, m, path, body) async {
          if (m == 'GET') return DeviceNamesResponse(200, f.profile().toJson());
          return f.ack({
            ...body!,
            'local_revision': '9007199254740993',
          }, f.profile(alias: 'A', revision: '2'));
        }),
      );
      await p.synchronize();
      expect((await service.read()).state.request, isNotNull);
      expect((await service.read()).problem, 'uncorrelated_ack');
    },
  );
  test('old ACK cannot decrease already known remote revision', () async {
    await service.personalize('A');
    final first = publisher(
      f.Transport((t, m, path, body) async {
        if (m == 'GET') {
          return DeviceNamesResponse(200, f.profile(revision: '7').toJson());
        }
        throw const SocketException('lost');
      }),
    );
    await first.synchronize();
    await first.dispose();
    service = f.service(dir);
    await service.load();
    var patches = 0;
    final p = publisher(
      f.Transport((t, m, path, body) async {
        if (m == 'GET' && path.endsWith('/self')) {
          return DeviceNamesResponse(
            200,
            f.profile(alias: 'A', revision: '9').toJson(),
          );
        }
        if (m == 'PATCH') {
          patches++;
          return f.ack(body!, f.profile(alias: 'A', revision: '8'));
        }
        return f.page([f.profile(alias: 'A', revision: '9')], revision: '9');
      }),
    );
    await p.synchronize();
    expect(patches, 1);
    expect((await service.read()).confirmedProfile!.profileRevision, '9');
  });
  test(
    'scope/identity change quarantines old sent body before new intention',
    () async {
      await service.personalize('Own alias');
      final first = publisher(
        f.Transport((t, m, path, body) async {
          if (m == 'GET') return DeviceNamesResponse(200, f.profile().toJson());
          throw const SocketException('lost');
        }),
      );
      await first.synchronize();
      await first.dispose();
      final old = (await service.read()).state.request!;
      target = f.target(deviceId: 'new-id', epoch: 2);
      final p = publisher(
        f.Transport((t, m, path, body) async {
          if (m == 'GET' && path.endsWith('/self')) {
            return DeviceNamesResponse(
              200,
              f.profile(id: 'new-id', sequence: '2').toJson(),
            );
          }
          if (m == 'PATCH') {
            expect(body!['request_id'], isNot(old.requestId));
            expect(body['custom_name'], 'Own alias');
            return f.ack(
              body,
              f.profile(
                id: 'new-id',
                sequence: '2',
                alias: 'Own alias',
                revision: '2',
              ),
            );
          }
          return f.page([
            f.profile(
              id: 'new-id',
              sequence: '2',
              alias: 'Own alias',
              revision: '2',
            ),
          ], revision: '2');
        }),
      );
      await p.synchronize();
      final s = (await service.read()).state;
      expect(s.toJson()['quarantine'], [old.toJson()]);
      expect(s.profile!.modelSequence, '2');
    },
  );
}
