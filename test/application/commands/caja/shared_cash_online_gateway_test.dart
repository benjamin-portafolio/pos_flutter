import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:uuid/uuid.dart';
import 'package:pos_flutter/application/sync/local_event_store.dart';
import 'package:pos_flutter/application/sync/models/sync_event.dart';
import 'package:pos_flutter/application/sync/sync_installation.dart';
import 'package:pos_flutter/application/sync/sync_network_gate.dart';
import 'package:pos_flutter/application/sync/sync_endpoint_config.dart';
import 'package:pos_flutter/data/local/sync/guarded_sync_client.dart';
import 'package:pos_flutter/data/repositories/http_shared_cash_online_gateway.dart';
import '../../../support/cash_harness.dart';
import '../../../support/cash_sync_harness.dart';

void main() {
  test(
    'enrolled exception carries independent device and administrator credentials',
    () async {
      final h = CashHarness();
      addTearDown(h.dispose);
      var exceptionSeen = false;
      final inner = MockClient((request) async {
        if (request.url.path == '/sync/cash/exception') {
          exceptionSeen = true;
          expect(request.headers['authorization'], 'Bearer operational-token');
          expect(
            request.headers['x-pos-admin-authorization'],
            'Basic ${base64Encode(utf8.encode('admin:private-password'))}',
          );
          expect(request.body, isNot(contains('private-password')));
          final body = jsonDecode(request.body) as Map;
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'event_id': (body['events'] as List).single['event_id'],
                  'status': 'accepted',
                },
              ],
            }),
            200,
          );
        }
        return http.Response(
          jsonEncode({'events': [], 'has_more': false}),
          200,
        );
      });
      final installation = SyncInstallation({
        'endpoint': 'http://test',
        'phase': 'active',
        'binding': {
          'server_instance_id': 'server',
          'generation_id': 'generation',
          'device_id': h.context.deviceId,
          'token': 'operational-token',
        },
      }, persist: (_) async {});
      final guarded = GuardedSyncClient(
        SyncNetworkGate(isServerSync: () => h.config.config.isServerSync),
        inner,
        installation: installation,
      );
      addTearDown(guarded.close);
      final sync = CashSyncHarness(h, guarded);
      final gateway = HttpSharedCashOnlineGateway(
        config: h.config,
        endpoint: SyncEndpointConfig(initialBaseUrl: 'http://test'),
        persistence: h.persistence,
        push: sync.push,
        pull: sync.pull,
        client: guarded,
      );
      final id = const Uuid().v4();
      await gateway.submit(
        SyncEvent(
          eventId: const Uuid().v4(),
          aggregateType: 'cash_session',
          aggregateId: id,
          eventType: 'caja_compartida_actualizada',
          deviceId: h.context.deviceId,
          userId: 'user',
          createdAtLocal: DateTime.now(),
          baseVersion: 1,
          payload: const {'action': 'exception'},
        ),
        [LocalEventRef.affects(refType: 'cash_session', refId: id)],
        adminPassword: 'private-password',
      );
      expect(exceptionSeen, true);
    },
  );
}
