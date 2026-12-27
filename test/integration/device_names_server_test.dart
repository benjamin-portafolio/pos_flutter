import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config_controller.dart';
import 'package:pos_flutter/application/device_names/device_names_runtime.dart';
import 'package:pos_flutter/application/device_names/device_names_service.dart';
import 'package:pos_flutter/application/device_names/device_names_target.dart';
import 'package:pos_flutter/application/device_names/device_names_response.dart';
import 'package:pos_flutter/application/device_names/device_names_transport.dart';
import 'package:pos_flutter/application/sync/sync_capability_store.dart';
import 'package:pos_flutter/application/sync/sync_endpoint_config.dart';
import 'package:pos_flutter/application/sync/sync_health_service.dart';
import 'package:pos_flutter/application/sync/sync_installation.dart';
import 'package:pos_flutter/application/sync/sync_network_gate.dart';
import 'package:pos_flutter/data/local/sync/guarded_sync_client.dart';
import 'package:pos_flutter/data/device_names/http_device_names_transport.dart';
import 'package:pos_flutter/data/local/device_names/file_device_names_repository.dart';
import 'package:pos_flutter/data/local/device_names/file_device_adoption_repository.dart';
import 'package:pos_flutter/data/local/device_names/file_device_directory_repository.dart';
import 'package:http/http.dart' as http;
import '../support/device_names/fixture.dart' as f;

void main() {
  final fixture = Platform.environment['POS_DEVICE_NAMES_S3_FIXTURE'];
  test(
    'S3 Dart -> real NestJS/PostgreSQL: register lost ACK, restart, edit/reset/directory',
    () async {
      final j = jsonDecode(await File(fixture!).readAsString()) as Map;
      final base = j['endpoint'] as String;
      final expectedSequence = j['expected_sequence'] as String? ?? '1';
      expect(Uri.parse(base).host, '127.0.0.1');
      final dir = await Directory.systemTemp.createTemp('pos-s3-http-');
      final config = AppConfigController(f.serverConfig());
      final endpoint = SyncEndpointConfig(initialBaseUrl: base);
      final gate = SyncNetworkGate(
        isServerSync: () => config.config.isServerSync,
      );
      final installation = SyncInstallation({
        'phase': 'active',
        'endpoint': base,
        'binding': {
          ...Map<String, Object?>.from(j['scope'] as Map),
          'device_id': j['device_id'],
          'token': j['token'],
        },
      }, persist: (_) async {});
      DeviceNamesService makeService() => DeviceNamesService(
        repository: FileDeviceNamesRepository(dir),
        information: f.Information(),
        localDeviceId: 's3-local-not-effective',
        isServerSync: () => true,
      );
      final cache = FileDeviceDirectoryRepository(dir);
      DeviceNamesRuntime makeRuntime(
        DeviceNamesService s,
        DeviceNamesTransport transport,
      ) => DeviceNamesRuntime(
        service: s,
        transport: transport,
        directory: cache,
        adoptions: FileDeviceAdoptionRepository(dir),
        config: config,
        endpoint: endpoint,
        installation: installation,
        gate: gate,
        capabilities: _Capabilities(),
      );
      var service = makeService();
      await service.personalize('Caja offline');
      final firstTransport = _LostReply(HttpDeviceNamesTransport(gate));
      var runtime = makeRuntime(service, firstTransport);
      final healthClient = GuardedSyncClient(
        gate,
        http.Client(),
        installation: installation,
      );
      final health = SyncHealthService(
        endpointConfig: endpoint,
        client: healthClient,
      );
      Future<void> observedHealth() async =>
          runtime.observeHealth(base, endpoint.revision, await health.check());
      try {
        await observedHealth();
        final pending = (await service.read()).state.request!;
        expect(pending.operation, 'register');
        expect(pending.state, 'sent');
        expect(pending.body, firstTransport.lostBody);
        await runtime.dispose();
        await service.dispose();
        service = makeService();
        runtime = makeRuntime(service, HttpDeviceNamesTransport(gate));
        await observedHealth();
        final registered = await service.read();
        expect(registered.displayName, 'Caja offline');
        expect(registered.pending, false);
        expect(registered.deviceId, j['device_id']);
        expect(registered.confirmedProfile!.modelSequence, expectedSequence);
        final original = registered.confirmedProfile!;
        expect(
          (await cache.read(
            original.scope,
          ))!.singleWhere((p) => p.deviceId == j['device_id']).deviceId,
          j['device_id'],
        );
        await service.personalize('Mostrador');
        await runtime.publisher.synchronize();
        expect(
          (await service.read()).confirmedProfile!.customName,
          'Mostrador',
        );
        await service.reset();
        await runtime.publisher.synchronize();
        final reset = await service.read();
        expect(reset.displayName, original.automaticName);
        expect(reset.confirmedProfile!.modelSequence, original.modelSequence);
        expect(reset.confirmedProfile!.modelKey, original.modelKey);
        expect(reset.pending, false);
        await runtime.dispose();
        await service.dispose();
        service = makeService();
        runtime = makeRuntime(service, HttpDeviceNamesTransport(gate));
        await observedHealth();
        expect(
          (await service.read()).confirmedProfile!.modelSequence,
          expectedSequence,
        );
      } finally {
        await runtime.dispose();
        await service.dispose();
        healthClient.close();
        await config.dispose();
        await dir.delete(recursive: true);
      }
    },
    skip: fixture == null
        ? 'Opt-in: requires a new S3 isolated server/cluster.'
        : false,
  );
}

class _LostReply implements DeviceNamesTransport {
  _LostReply(this.inner);
  final DeviceNamesTransport inner;
  Map<String, Object?>? lostBody;
  @override
  Future<DeviceNamesResponse> send(
    DeviceNamesTarget target,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async {
    final response = await inner.send(target, method, path, body: body);
    if (method == 'POST' && response.status == 200 && lostBody == null) {
      lostBody = body;
      throw const SocketException('intentionally lost committed ACK');
    }
    return response;
  }

  @override
  void close() => inner.close();
}

class _Capabilities implements SyncCapabilityStore {
  @override
  Future<List<String>?> read(String endpoint) async => null;
  @override
  Future<void> write(String endpoint, List<String> capabilities) async {}
}
