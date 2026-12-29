// Opt-in S5: real loopback NestJS/PostgreSQL and independent synthetic stores.
import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:pos_flutter/application/config/app_config_controller.dart';
import 'package:pos_flutter/application/device_names/contracts/device_scope.dart';
import 'package:pos_flutter/application/device_names/device_names_resolver.dart';
import 'package:pos_flutter/application/device_names/device_names_response.dart';
import 'package:pos_flutter/application/device_names/device_names_runtime.dart';
import 'package:pos_flutter/application/device_names/device_names_service.dart';
import 'package:pos_flutter/application/device_names/device_names_target.dart';
import 'package:pos_flutter/application/device_names/device_names_transport.dart';
import 'package:pos_flutter/application/sync/sync_capability_store.dart';
import 'package:pos_flutter/application/sync/sync_endpoint_config.dart';
import 'package:pos_flutter/application/sync/sync_health_service.dart';
import 'package:pos_flutter/application/sync/sync_installation.dart';
import 'package:pos_flutter/application/sync/sync_network_gate.dart';
import 'package:pos_flutter/data/device_names/http_device_names_transport.dart';
import 'package:pos_flutter/data/local/device_names/file_device_adoption_repository.dart';
import 'package:pos_flutter/data/local/device_names/file_device_directory_repository.dart';
import 'package:pos_flutter/data/local/device_names/file_device_names_repository.dart';
import 'package:pos_flutter/data/local/sync/guarded_sync_client.dart';
import '../support/device_names/fixture.dart' as f;

void main() {
  final fixture = Platform.environment['POS_DEVICE_NAMES_S5_SCOPES'];
  test(
    'S5 real destinations/generation/late HTTP pages/corruption',
    () async {
      final j = jsonDecode(await File(fixture!).readAsString()) as Map;
      expect(
        j['runtime'],
        startsWith(
          '/Users/benjamin/Projects/POS/pos_flutter/.dart_tool/s5scopes-',
        ),
      );
      final aj = Map.of(j['a'] as Map), bj = Map.of(j['b'] as Map);
      final clients = <_Client>[];
      Future<_Client> make(Map cfg, String key, String store) async {
        final c = await _Client.create(cfg, key, store: store);
        clients.add(c);
        return c;
      }

      Future<void> move(_Client c, Map cfg) async {
        await c.gate.pause();
        c.endpoint.updateFromInput(cfg['endpoint'] as String);
        c.installation.value = {
          'phase': 'active',
          'endpoint': cfg['endpoint'],
          'binding': {
            ...Map<String, Object?>.from(cfg['scope'] as Map),
            ...Map<String, Object?>.from(cfg['clients']['a'] as Map),
          },
        };
        c.gate.resume();
        await c.names.refresh();
      }

      final records = <Map<String, Object?>>[];
      try {
        final a = await make(aj, 'a', 'scope-a');
        await a.service.personalize('Propio A');
        await a.observe();
        final ap = await make(aj, 'b', 'peer-a');
        await ap.service.personalize('Solo A');
        await ap.observe();
        final bp = await make(bj, 'b', 'peer-b');
        await bp.service.personalize('Solo B');
        await bp.observe();
        final b = await make(bj, 'a', 'scope-b');
        await b.service.personalize('Propio B');
        await b.observe();
        final ownA = (await a.service.read()).confirmedProfile!,
            ownB = (await b.service.read()).confirmedProfile!;
        final peerA = (await ap.service.read()).deviceId,
            peerB = (await bp.service.read()).deviceId;
        expect(ownA.deviceId, ownB.deviceId);
        expect(ownA.modelSequence, '1');
        expect(ownB.modelSequence, '2');
        expect(ownA.scope.registryId, isNot(ownB.scope.registryId));
        await a.runtime.publisher.synchronize();
        await a.names.refresh();
        expect(a.names.label(peerA), contains('Solo A'));
        a.transport.hold('PATCH');
        await a.service.personalize('Intención A en tránsito');
        await a.transport.arrived.future;
        await move(a, bj);
        expect((await a.service.read()).confirmedProfile, isNull);
        expect(a.names.label(peerA), peerA);
        a.transport.release();
        await a.runtime.publisher.synchronize();
        expect((await a.service.read()).confirmedProfile, isNull);
        await a.observe();
        await a.names.refresh();
        var own = (await a.service.read()).confirmedProfile!;
        expect(own.scope.registryId, ownB.scope.registryId);
        expect(own.modelSequence, '2');
        expect(a.names.label(peerA), peerA);
        expect(a.names.label(peerB), contains('Solo B'));
        records.add({
          'case': 'destination_late_mutation',
          'same_device_id': true,
          'a_number': '1',
          'b_number': '2',
          'stale_ack_applied': false,
        });

        // Hold a complete actual HTTP directory response, then change destination.
        await move(a, aj);
        await a.observe();
        a.transport.hold('DIRECTORY');
        final download = a.runtime.publisher.synchronize();
        await a.transport.arrived.future;
        await move(a, bj);
        a.transport.release();
        await download;
        await a.names.refresh();
        expect(a.names.label(peerA), peerA);
        await a.observe();
        expect((await a.service.read()).confirmedProfile!.modelSequence, '2');
        records.add({
          'case': 'destination_late_directory',
          'stale_snapshot_published': false,
        });

        // A response committed in the old generation cannot confirm in the new one.
        final oldTarget = a.runtime.currentTarget()!;
        a.transport.hold('PATCH');
        await a.service.personalize('Antes de generación');
        await a.transport.arrived.future;
        final response = await http.post(
          Uri.parse('${bj['supervisor']}/generation'),
          headers: {'X-S5-Control': bj['control'] as String},
        );
        expect(response.statusCode, 200, reason: response.body);
        final gen = jsonDecode(response.body) as Map;
        final newB = {...bj, 'scope': gen['scope'], 'clients': gen['clients']};
        final rejected = await http.get(
          Uri.parse('${bj['endpoint']}/sync/devices/self'),
          headers: oldTarget.headers,
        );
        expect(rejected.statusCode, isNot(200));
        await move(a, newB);
        expect((await a.service.read()).confirmedProfile, isNull);
        a.transport.release();
        await a.runtime.publisher.synchronize();
        await a.observe();
        own = (await a.service.read()).confirmedProfile!;
        expect(own.scope.generationId, (gen['scope'] as Map)['generation_id']);
        expect(own.modelSequence, '2');
        expect(own.scope.registryId, ownB.scope.registryId);
        records.add({
          'case': 'generation_late_mutation',
          'old_authorization_status': rejected.statusCode,
          'number': '2',
          'registry_preserved': true,
        });

        // Real keyset pages, with a lost second page: never replace the complete cache.
        final scope = DeviceScope.fromJson(gen['scope']);
        final before = await a.runtime.directory.read(scope);
        expect(before!.length, 2);
        final third = await make(newB, 'reinstalled', 'third-b');
        await third.service.personalize('Tercero B');
        await third.observe();
        final thirdId = (await third.service.read()).deviceId;
        expect(
          (await third.service.read()).confirmedProfile!.modelSequence,
          '3',
        );
        a.transport.paginate = true;
        a.transport.dropNextPage = true;
        await a.runtime.publisher.synchronize();
        expect((await a.runtime.directory.read(scope))!.length, 2);
        await a.names.refresh();
        expect(a.names.label(thirdId), thirdId);
        await a.runtime.publisher.synchronize(retryExplicitly: true);
        expect((await a.runtime.directory.read(scope))!.length, 3);
        await a.names.refresh();
        expect(a.names.label(thirdId), contains('Tercero B'));
        records.add({
          'case': 'real_partial_pages',
          'retained_count': 2,
          'complete_count': 3,
          'lost_second_page': true,
        });
        final cache = File(
          '${j['runtime']}/client-scope-a/Application Support/device_directory.${scope.registryId}.v1.json',
        );
        await cache.writeAsString('{broken', flush: true);
        final recovered = await a.runtime.directory.read(scope);
        expect(recovered, isNotNull);
        expect(recovered!.length, greaterThanOrEqualTo(2));
        expect(
          recovered.every((p) => p.scope.registryId == scope.registryId),
          true,
        );
        await a.runtime.publisher.synchronize(retryExplicitly: true);
        expect((await a.runtime.directory.read(scope))!.length, 3);
        records.add({
          'case': 'real_corrupt_cache',
          'last_valid_recovered': true,
          'http_repaired_count': 3,
        });
        await move(a, aj);
        await a.observe();
        await a.names.refresh();
        expect((await a.service.read()).confirmedProfile!.modelSequence, '1');
        expect(a.names.label(peerA), contains('Solo A'));
        expect(a.names.label(thirdId), thirdId);
        records.add({
          'case': 'return_to_original_destination',
          'number': '1',
          'no_other_scope_names': true,
        });
      } finally {
        for (final c in clients) {
          c.transport.release();
          await c.close();
        }
        await File(
          '${j['evidence']}/scopes-results.json',
        ).writeAsString(const JsonEncoder.withIndent('  ').convert(records));
      }
    },
    skip: fixture == null ? 'Requires a NEW S5 scopes fixture' : false,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}

class _ControlledTransport implements DeviceNamesTransport {
  _ControlledTransport(this.inner);
  final DeviceNamesTransport inner;
  String? holding;
  Completer<void> arrived = Completer<void>(), _released = Completer<void>();
  bool paginate = false, dropNextPage = false;
  void hold(String kind) {
    holding = kind;
    arrived = Completer<void>();
    _released = Completer<void>();
  }

  void release() {
    if (!_released.isCompleted) _released.complete();
  }

  @override
  Future<DeviceNamesResponse> send(
    DeviceNamesTarget t,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async {
    final directory = path.startsWith('/sync/devices?');
    final requested = paginate && directory
        ? path.replaceFirst('limit=100', 'limit=1')
        : path;
    final result = await inner.send(t, method, requested, body: body);
    if (result.status == 200 &&
        directory &&
        path.contains('cursor=') &&
        dropNextPage) {
      dropNextPage = false;
      throw const SocketException('Discarded actual second HTTP page');
    }
    if (result.status == 200 &&
        (holding == method || (holding == 'DIRECTORY' && directory))) {
      holding = null;
      arrived.complete();
      await _released.future;
    }
    return result;
  }

  @override
  void close() {
    release();
    inner.close();
  }
}

class _Client {
  _Client(
    this.service,
    this.runtime,
    this.config,
    this.endpoint,
    this.installation,
    this.gate,
    this.transport,
    this.healthClient,
    this.health,
    this.names,
  );
  final DeviceNamesService service;
  final DeviceNamesRuntime runtime;
  final AppConfigController config;
  final SyncEndpointConfig endpoint;
  final SyncInstallation installation;
  final SyncNetworkGate gate;
  final _ControlledTransport transport;
  final GuardedSyncClient healthClient;
  final SyncHealthService health;
  final DeviceNamesResolver names;
  bool closed = false;
  static Future<_Client> create(Map j, String key, {String? store}) async {
    final base = j['endpoint'] as String;
    final identity = Map<String, Object?>.from(j['clients'][key] as Map);
    final dir = Directory(
      '${j['runtime']}/client-${store ?? key}/Application Support',
    );
    await dir.create(recursive: true);
    final config = AppConfigController(f.serverConfig());
    final endpoint = SyncEndpointConfig(initialBaseUrl: base);
    final gate = SyncNetworkGate(
      isServerSync: () => config.config.isServerSync,
    );
    final binding = identity['token'] == null
        ? null
        : <String, Object?>{
            'phase': 'active',
            'endpoint': base,
            'binding': {
              ...Map<String, Object?>.from(j['scope'] as Map),
              ...identity,
            },
          };
    final installation = SyncInstallation(
      binding,
      persist: (v) async => File(
        '${dir.path}/installation-fixture.json',
      ).writeAsString(jsonEncode(v)),
    );
    final service = DeviceNamesService(
      repository: FileDeviceNamesRepository(dir),
      information: f.Information(),
      localDeviceId: identity['token'] == null
          ? identity['device_id'] as String
          : 's5-transient-$key',
      isServerSync: () => config.config.isServerSync,
    );
    final directory = FileDeviceDirectoryRepository(dir);
    final transport = _ControlledTransport(HttpDeviceNamesTransport(gate));
    final runtime = DeviceNamesRuntime(
      service: service,
      transport: transport,
      directory: directory,
      adoptions: FileDeviceAdoptionRepository(dir),
      config: config,
      endpoint: endpoint,
      installation: installation,
      gate: gate,
      capabilities: _Capabilities(),
    );
    final hc = GuardedSyncClient(
      gate,
      http.Client(),
      installation: installation,
    );
    final health = SyncHealthService(endpointConfig: endpoint, client: hc);
    final names = DeviceNamesResolver(
      service: service,
      directory: directory,
      runtime: runtime,
    );
    await runtime.initialize();
    await names.refresh();
    return _Client(
      service,
      runtime,
      config,
      endpoint,
      installation,
      gate,
      transport,
      hc,
      health,
      names,
    );
  }

  Future<void> observe() async => runtime.observeHealth(
    endpoint.baseUrl,
    endpoint.revision,
    await health.check(),
  );
  Future<void> close() async {
    if (closed) return;
    closed = true;
    names.dispose();
    await runtime.dispose();
    await service.dispose();
    healthClient.close();
    await config.dispose();
  }
}

class _Capabilities implements SyncCapabilityStore {
  @override
  Future<List<String>?> read(String endpoint) async => null;
  @override
  Future<void> write(String endpoint, List<String> capabilities) async {}
}
