import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/data/local/recovery/http_recovery_admin_client.dart';

const server = '11111111-1111-4111-8111-111111111111';
const generation = '22222222-2222-4222-8222-222222222222';
const eventId = '33333333-3333-4333-8333-333333333333';
const destination = 'https://pos.example';
const credential = 'Mi contraseña administrativa';
Map<String, Object?> identity() => {
  'server_instance_id': server,
  'generation_id': generation,
  'protocol_version': 1,
};
Map<String, Object?> row([String sequence = '9007199254740993']) => {
  'event_id': eventId,
  'aggregate_type': 'product',
  'aggregate_id': eventId,
  'event_type': 'producto_actualizado',
  'device_id': 'tablet-01',
  'user_id': 'admin',
  'server_sequence': sequence,
  'created_at_local': '2026-11-30T10:39:00Z',
  'created_at_server': '2026-11-30T10:42:00Z',
  'sync_status': 'synced',
  'rejection_reason': null,
};
http.Response response(Object data, [int code = 200]) => http.Response(
  jsonEncode(data),
  code,
  headers: {'content-type': 'application/json; charset=utf-8'},
);

void main() {
  test(
    'authenticates only the validated destination and keeps bigint pagination exact',
    () async {
      final calls = <http.Request>[];
      final client = HttpRecoveryAdminClient(
        clientFactory: () => MockClient((r) async {
          calls.add(r);
          if (r.url.path == '/sync/health') {
            expect(r.headers.containsKey('Authorization'), isFalse);
            return response({
              ...identity(),
              'recovery_protocol': 1,
              'sync_protocol': 2,
            });
          }
          expect(r.method, 'GET');
          expect(r.followRedirects, isFalse);
          expect(
            r.headers['Authorization'],
            'Basic ${base64Encode(utf8.encode('admin:$credential'))}',
          );
          expect(r.headers['X-POS-Server'], server);
          expect(r.headers['X-POS-Generation'], generation);
          expect(r.headers['X-POS-Protocol'], '1');
          if (r.url.queryParameters['before'] != null) {
            expect(r.url.queryParameters['before'], '9007199254740993');
            return response({
              ...identity(),
              'events': [row('9007199254740992')],
              'next_before': null,
            });
          }
          return response({
            ...identity(),
            'events': [row()],
            'next_before': '9007199254740993',
          });
        }),
      );
      final first = await client.listEvents(
        mode: AppMode.serverSync,
        destination: destination,
        credential: credential,
      );
      final second = await client.listEvents(
        mode: AppMode.serverSync,
        destination: destination,
        credential: credential,
        snapshot: first,
        before: first['next_before'] as String,
      );
      expect(second['next_before'], isNull);
      expect(calls.map((r) => r.url.path), [
        '/sync/health',
        '/recovery-admin/events',
        '/recovery-admin/events',
      ]);
    },
  );

  test(
    'loads payload only through the detail endpoint using the verified identity',
    () async {
      final client = HttpRecoveryAdminClient(
        clientFactory: () => MockClient((r) async {
          expect(r.url.path, '/recovery-admin/events/$eventId');
          expect(r.headers['X-POS-Generation'], generation);
          return response({
            ...identity(),
            'event': {
              'event_id': eventId,
              'payload': {'nombre': 'Café'},
              'payload_omitted': false,
            },
          });
        }),
      );
      final detail = await client.eventDetails(
        mode: AppMode.serverSync,
        destination: destination,
        credential: credential,
        snapshot: identity(),
        eventId: eventId,
      );
      expect(detail['payload'], {'nombre': 'Café'});
    },
  );

  test(
    'standalone never creates an HTTP client, including detail requests',
    () async {
      var created = 0;
      final client = HttpRecoveryAdminClient(
        clientFactory: () {
          created++;
          return MockClient((_) async => response({}));
        },
      );
      await expectLater(
        client.listEvents(
          mode: AppMode.standalone,
          destination: destination,
          credential: credential,
        ),
        throwsStateError,
      );
      await expectLater(
        client.eventDetails(
          mode: AppMode.standalone,
          destination: destination,
          credential: credential,
          snapshot: identity(),
          eventId: eventId,
        ),
        throwsStateError,
      );
      expect(created, 0);
    },
  );

  test('refuses remote plain HTTP before creating a client', () async {
    var created = 0;
    final client = HttpRecoveryAdminClient(
      clientFactory: () {
        created++;
        return MockClient((_) async => response({}));
      },
    );
    await expectLater(
      client.listEvents(
        mode: AppMode.serverSync,
        destination: 'http://public.example',
        credential: credential,
      ),
      throwsFormatException,
    );
    expect(created, 0);
  });

  test(
    'rejects identity mismatch, invalid ordering, invalid metadata and nonadvancing pagination',
    () async {
      for (final body in [
        {
          ...identity(),
          'generation_id': server,
          'events': [],
          'next_before': null,
        },
        {
          ...identity(),
          'events': [row('2'), row('3')],
          'next_before': null,
        },
        {
          ...identity(),
          'events': [
            {...row(), 'created_at_server': 'invalid'},
          ],
          'next_before': null,
        },
        {
          ...identity(),
          'events': [
            {...row(), 'sync_status': 'unknown'},
          ],
          'next_before': null,
        },
        {...identity(), 'events': [], 'next_before': '10'},
        {
          ...identity(),
          'events': [row()],
          'next_before': '9223372036854775808',
        },
        {
          ...identity(),
          'events': [row()],
          'next_before': '1',
        },
      ]) {
        final client = HttpRecoveryAdminClient(
          clientFactory: () => MockClient((_) async => response(body)),
        );
        await expectLater(
          client.listEvents(
            mode: AppMode.serverSync,
            destination: destination,
            credential: credential,
            snapshot: identity(),
          ),
          throwsFormatException,
        );
      }
    },
  );

  test('rejects incompatible health before sending a credential', () async {
    final calls = <http.Request>[];
    final client = HttpRecoveryAdminClient(
      clientFactory: () => MockClient((r) async {
        calls.add(r);
        return response({
          ...identity(),
          'recovery_protocol': 99,
          'sync_protocol': 2,
        });
      }),
    );
    await expectLater(
      client.listEvents(
        mode: AppMode.serverSync,
        destination: destination,
        credential: credential,
      ),
      throwsFormatException,
    );
    expect(calls.length, 1);
    expect(calls.single.headers.containsKey('Authorization'), isFalse);
  });

  for (final code in [401, 403, 404, 409, 423, 503]) {
    test('surfaces administrative error HTTP $code', () async {
      final client = HttpRecoveryAdminClient(
        clientFactory: () => MockClient((_) async => response({}, code)),
      );
      await expectLater(
        client.listEvents(
          mode: AppMode.serverSync,
          destination: destination,
          credential: credential,
          snapshot: identity(),
        ),
        throwsFormatException,
      );
    });
  }

  test(
    'handles omitted payload explicitly and rejects an inconsistent detail',
    () async {
      for (final omitted in [true, false]) {
        final client = HttpRecoveryAdminClient(
          clientFactory: () => MockClient(
            (_) async => response({
              ...identity(),
              'event': {
                'event_id': eventId,
                'payload': null,
                'payload_omitted': omitted,
              },
            }),
          ),
        );
        final future = client.eventDetails(
          mode: AppMode.serverSync,
          destination: destination,
          credential: credential,
          snapshot: identity(),
          eventId: eventId,
        );
        if (omitted) {
          expect((await future)['payload_omitted'], true);
        } else {
          await expectLater(future, throwsFormatException);
        }
      }
    },
  );
}
