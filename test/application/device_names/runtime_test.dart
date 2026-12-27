import 'package:pos_flutter/application/device_names/device_profile_adoption.dart';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/config/app_config_controller.dart';
import 'package:pos_flutter/application/device_names/device_names_runtime.dart';
import 'package:pos_flutter/application/device_names/device_names_response.dart';
import 'package:pos_flutter/application/sync/sync_capability_store.dart';
import 'package:pos_flutter/application/sync/sync_endpoint_config.dart';
import 'package:pos_flutter/application/sync/sync_installation.dart';
import 'package:pos_flutter/application/sync/sync_network_gate.dart';
import 'package:pos_flutter/application/sync/models/sync_health_check.dart';
import 'package:pos_flutter/data/local/device_names/file_device_adoption_repository.dart';
import 'package:pos_flutter/data/local/device_names/file_device_directory_repository.dart';
import '../../support/device_names/fixture.dart' as f;

void main() {
  late Directory dir;
  late AppConfigController config;
  late SyncEndpointConfig endpoint;
  late SyncInstallation installation;
  late SyncNetworkGate gate;
  late DeviceNamesRuntime runtime;
  late f.Transport transport;
  Map<String, Object?> installed({String phase = 'active'}) => {
    'phase': phase,
    'endpoint': endpoint.baseUrl,
    'binding': {
      'device_id': f.effectiveId,
      'server_instance_id': f.scope.serverInstanceId,
      'generation_id': f.scope.generationId,
      'token': 'a' * 64,
    },
  };
  Future<void> health({
    List<String> capabilities = const ['device_profiles_v1'],
    String status = 'ready',
    String mode = 'active',
    bool recovery = false,
  }) => runtime.observeHealth(
    endpoint.baseUrl,
    endpoint.revision,
    SyncHealthCheck.fromResponse(
      statusCode: 200,
      body: jsonEncode({
        'status': 'ok',
        'capabilities': capabilities,
        'server_instance_id': f.scope.serverInstanceId,
        'generation_id': f.scope.generationId,
        'server_mode': mode,
        'recovery_enabled': recovery,
        'baseline_bootstrap_required': false,
        'device_registry': {
          'registry_id': f.scope.registryId,
          'contract_version': 1,
          'status': status,
        },
      }),
    ),
  );
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pos-names-runtime-');
    config = AppConfigController(f.serverConfig());
    endpoint = SyncEndpointConfig(initialBaseUrl: 'http://localhost:1234');
    installation = SyncInstallation(installed(), persist: (_) async {});
    gate = SyncNetworkGate(isServerSync: () => config.config.isServerSync);
    transport = f.Transport((t, m, path, body) async {
      if (m == 'GET' && path.endsWith('/self')) {
        return DeviceNamesResponse(200, f.profile().toJson());
      }
      if (m == 'PATCH') {
        return f.ack(
          body!,
          f.profile(alias: body['custom_name'] as String?, revision: '2'),
        );
      }
      return f.page([f.profile()]);
    });
    final service = f.service(dir, server: () => config.config.isServerSync);
    runtime = DeviceNamesRuntime(
      service: service,
      transport: transport,
      directory: FileDeviceDirectoryRepository(dir),
      adoptions: FileDeviceAdoptionRepository(dir),
      config: config,
      endpoint: endpoint,
      installation: installation,
      gate: gate,
      capabilities: _Capabilities(),
    );
  });
  tearDown(() async {
    await runtime.dispose();
    await runtime.service.dispose();
    await config.dispose();
    await dir.delete(recursive: true);
  });
  test(
    'own cached profile is hidden after effective identity changes before activation',
    () async {
      await health();
      expect((await runtime.service.read()).confirmedProfile, isNotNull);
      installation.value = installed(phase: 'needs_pull');
      (installation.value!['binding'] as Map)['device_id'] = 'new-effective-id';
      final own = await runtime.service.read();
      expect(own.confirmedProfile, isNull);
      expect(own.deviceId, 'new-effective-id');
      final count = transport.calls.length;
      await health();
      expect(transport.calls.length, count);
    },
  );
  test(
    'expired legacy credential cannot publish or gain commercial headers',
    () async {
      installation.value = null;
      await FileDeviceAdoptionRepository(dir).write(
        DeviceProfileAdoption.fromJson({
          'request_id': '55555555-5555-4555-8555-555555555555',
          'scope': f.scope.toJson(),
          'device_id': f.localId,
          'secret': 'b' * 64,
          'state': 'approved',
          'expires_at': DateTime.now()
              .subtract(const Duration(seconds: 1))
              .toUtc()
              .toIso8601String(),
          'endpoint': endpoint.baseUrl,
        }),
      );
      await health();
      expect(transport.calls, isEmpty);
      expect(runtime.currentTarget(), isNull);
      expect(installation.headers, isEmpty);
    },
  );

  test(
    'standalone never requests names or capacity, keeps local alias without work',
    () async {
      config.update(AppConfig.initial.copyWith(setupCompleted: true));
      await runtime.initialize();
      await runtime.service.personalize('Local');
      await health();
      expect(transport.calls, isEmpty);
      expect((await runtime.service.read()).state.request, isNull);
      expect((await runtime.service.read()).state.intent, isNull);
      expect(runtime.currentTarget(), isNull);
      await expectLater(
        runtime.requestLegacyAdoption(f.scope),
        throwsStateError,
      );
      expect(transport.calls, isEmpty);
    },
  );
  test(
    'needs_pull sends nothing; activated binding uses effective id only',
    () async {
      installation.value = installed(phase: 'needs_pull');
      await health();
      expect(transport.calls, isEmpty);
      await installation.activate();
      await health();
      expect(transport.calls, isNotEmpty);
      expect(
        transport.calls.every(
          (v) => (v['target'] as dynamic).deviceId == f.effectiveId,
        ),
        true,
      );
    },
  );
  test(
    'initial enrollment and closed gate defer names without reserving local id',
    () async {
      config.update(config.config.copyWith(initialSyncPending: true));
      await health();
      expect(transport.calls, isEmpty);
      config.update(config.config.copyWith(initialSyncPending: false));
      await gate.pause();
      await health();
      expect(transport.calls, isEmpty);
      gate.resume();
      await health();
      expect(transport.calls, isNotEmpty);
    },
  );
  test(
    'old server, unavailable registry and recovery do not call names',
    () async {
      await health(capabilities: []);
      await health(status: 'unavailable');
      await health(mode: 'recovering');
      expect(transport.calls, isEmpty);
    },
  );
  test(
    '404 after cached capability invalidates capability, local alias survives',
    () async {
      transport = f.Transport(
        (t, m, p, b) async => const DeviceNamesResponse(404, null),
      );
      // Replace only the transport handler through a separate runtime.
      await runtime.dispose();
      runtime = DeviceNamesRuntime(
        service: runtime.service,
        transport: transport,
        directory: FileDeviceDirectoryRepository(dir),
        adoptions: FileDeviceAdoptionRepository(dir),
        config: config,
        endpoint: endpoint,
        installation: installation,
        gate: gate,
        capabilities: _Capabilities(),
      );
      await runtime.service.personalize('Local');
      await health();
      expect(runtime.currentTarget(), isNull);
      expect((await runtime.service.read()).displayName, 'Local');
      final count = transport.calls.length;
      await runtime.publisher.synchronize();
      expect(transport.calls.length, count);
    },
  );
  test(
    'URL away/back increments epoch and old health cannot authorize destination',
    () async {
      await health();
      final before = runtime.currentTarget()!;
      endpoint.updateFromInput('http://different:1234');
      endpoint.updateFromInput('http://localhost:1234');
      expect(runtime.currentTarget(), isNull);
      await health();
      expect(
        runtime.currentTarget()!.transportEpoch,
        greaterThan(before.transportEpoch),
      );
      await runtime.observeHealth(
        endpoint.baseUrl,
        0,
        SyncHealthCheck.fromResponse(statusCode: 200, body: '{}'),
      );
      expect(runtime.currentTarget(), isNotNull);
    },
  );
  test(
    'legacy request persists secret before HTTP, lost response replays, approval is explicit',
    () async {
      installation.value = null;
      await health(mode: 'empty');
      expect(transport.calls, isEmpty);
      var attempts = 0;
      String? requestId;
      final adoptionTransport = f.Transport((t, m, path, body) async {
        final disk = await FileDeviceAdoptionRepository(dir).read();
        expect(disk, isNotNull);
        expect(t.headers['Authorization'], 'Bearer ${disk!.secret}');
        requestId ??= disk.requestId;
        expect(disk.requestId, requestId);
        if (m == 'POST' && attempts++ == 0) throw const SocketException('lost');
        return DeviceNamesResponse(200, {
          'contract_version': 1,
          'request_id': disk.requestId,
          'device_id': f.localId,
          'scope': f.scope.toJson(),
          'state': 'pending',
          'expires_at': DateTime.now()
              .add(const Duration(minutes: 10))
              .toUtc()
              .toIso8601String(),
        });
      });
      await runtime.dispose();
      runtime = DeviceNamesRuntime(
        service: runtime.service,
        transport: adoptionTransport,
        directory: FileDeviceDirectoryRepository(dir),
        adoptions: FileDeviceAdoptionRepository(dir),
        config: config,
        endpoint: endpoint,
        installation: installation,
        gate: gate,
        capabilities: _Capabilities(),
      );
      await health(mode: 'empty');
      await expectLater(
        runtime.requestLegacyAdoption(f.scope),
        throwsA(isA<SocketException>()),
      );
      final result = await runtime.requestLegacyAdoption(f.scope);
      expect(result['state'], 'pending');
      expect(result.containsKey('secret'), false);
      expect(result['fingerprint'], hasLength(64));
      expect(runtime.currentTarget(), isNull);
      expect(
        adoptionTransport.calls.every(
          (v) => v['path'] == '/sync/device-profile-adoptions',
        ),
        true,
      );
    },
  );
}

class _Capabilities implements SyncCapabilityStore {
  final data = <String, List<String>>{};
  @override
  Future<List<String>?> read(String endpoint) async => data[endpoint];
  @override
  Future<void> write(String endpoint, List<String> capabilities) async {
    data[endpoint] = capabilities;
  }
}
