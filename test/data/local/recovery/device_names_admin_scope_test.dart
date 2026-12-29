import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/data/local/recovery/http_recovery_admin_client.dart';

const server = '11111111-1111-4111-8111-111111111111';
const generation = '22222222-2222-4222-8222-222222222222';
const registry = '33333333-3333-4333-8333-333333333333';
void main() {
  for (final behavior in ['ready', 'old', 'unauthorized', 'foreign']) {
    test(
      'administrative names scope uses same authenticated destination: $behavior',
      () async {
        final paths = <String>[];
        final client = HttpRecoveryAdminClient(
          clientFactory: () => MockClient((request) async {
            paths.add(request.url.path);
            expect(request.url.host, 'admin.example');
            final identity = {
              'server_instance_id': server,
              'generation_id': generation,
            };
            if (request.url.path == '/sync/health') {
              return http.Response(
                jsonEncode({
                  ...identity,
                  'recovery_protocol': 1,
                  'sync_protocol': 2,
                  'device_names_scope': {'registry_id': 'untrusted-extension'},
                  if (behavior != 'old') ...{
                    'capabilities': ['device_profiles_v1'],
                    'device_registry': {
                      'registry_id': registry,
                      'status': 'ready',
                      'contract_version': 1,
                    },
                  },
                }),
                200,
              );
            }
            expect(request.headers['Authorization'], startsWith('Basic '));
            expect(request.headers['X-POS-Server'], server);
            expect(request.headers['X-POS-Generation'], generation);
            if (request.url.path == '/recovery-admin/device-profiles/status') {
              if (behavior == 'unauthorized') return http.Response('{}', 403);
              return http.Response(
                jsonEncode({
                  'contract_version': 1,
                  ...identity,
                  if (behavior == 'foreign')
                    'generation_id': '44444444-4444-4444-8444-444444444444',
                  'device_registry': {'registry_id': registry},
                }),
                200,
              );
            }
            return http.Response(
              jsonEncode({
                'protocol_version': 1,
                ...identity,
                'revision': 1,
                'recovery_enabled': false,
                'requests': [],
                'eligibility': {'eligible': false, 'reasons': []},
              }),
              200,
            );
          }),
        );
        final snapshot = await client.inspect(
          mode: AppMode.serverSync,
          destination: 'https://admin.example',
          credential: 'test-password',
        );
        expect(
          snapshot['device_names_scope'],
          behavior == 'ready'
              ? {
                  'registry_id': registry,
                  'server_instance_id': server,
                  'generation_id': generation,
                }
              : null,
        );
        expect(
          paths.where((p) => p.contains('device-profiles')).length,
          behavior == 'old' ? 0 : 1,
        );
        expect(
          paths.every(
            (p) => p == '/sync/health' || p.startsWith('/recovery-admin/'),
          ),
          isTrue,
        );
        client.cancel();
      },
    );
  }
}
