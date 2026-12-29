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
import 'package:pos_flutter/data/local/identity/device_identity_file_store.dart';
import 'package:pos_flutter/data/local/sync/guarded_sync_client.dart';
import '../support/device_names/fixture.dart' as f;

void main() {
  final fixture = Platform.environment['POS_DEVICE_NAMES_S5_FIXTURE'];
  test(
    'S5 independent Flutter clients -> real NestJS/PG -> resolver',
    () async {
      final j = jsonDecode(await File(fixture!).readAsString()) as Map;
      final root = Directory(j['runtime'] as String);
      expect(
        root.path,
        startsWith(
          '/Users/benjamin/Projects/POS/pos_flutter/.dart_tool/device-names-s5-',
        ),
      );
      expect(Uri.parse(j['endpoint'] as String).host, '127.0.0.1');
      final results = <Map<String, Object?>>[];
      final clients = <_Client>[];
      Future<_Client> client(
        String key, {
        bool loseRegister = false,
        bool loseEdit = false,
        String? store,
      }) async {
        final c = await _Client.create(
          j,
          key,
          store: store,
          loseRegister: loseRegister,
          loseEdit: loseEdit,
        );
        clients.add(c);
        return c;
      }

      Future<Map> control(String path, [Map<String, Object?>? body]) async {
        final r = await http.post(
          Uri.parse('${j['supervisor']}$path'),
          headers: {
            'Content-Type': 'application/json',
            'X-S5-Control': j['control'] as String,
          },
          body: jsonEncode(body ?? {}),
        );
        expect(r.statusCode, 200, reason: r.body);
        return jsonDecode(r.body) as Map;
      }

      void record(String id, String result) =>
          results.add({'case': id, 'result': result});
      try {
        var a = await client('a', loseRegister: true);
        var b = await client('b');
        await a.service.personalize('Caja Á offline');
        await b.service.personalize('Caja B offline');
        // Both repositories have durable local choices before either sees health.
        expect(a.transport.calls, 0);
        expect(b.transport.calls, 0);
        await Future.wait([a.observe(), b.observe()]);
        expect((await a.service.read()).state.request!.state, 'sent');
        final firstRequest = a.transport.lostBody;
        final pid = await control('/restart');
        expect(pid['before'], isNot(pid['after']));
        await a.close();
        a = await client('a');
        await a.observe();
        expect(firstRequest, isNotNull);
        final ap = (await a.service.read()).confirmedProfile!;
        final bp = (await b.service.read()).confirmedProfile!;
        expect({ap.modelSequence, bp.modelSequence}, {'1', '2'});
        expect(ap.modelKey, bp.modelKey);
        expect(ap.deviceId, isNot(bp.deviceId));
        expect((await a.service.read()).pending, false);
        expect(ap.customName, 'Caja Á offline');
        await b.runtime.publisher.synchronize();
        await b.names.refresh();
        expect(b.names.label(ap.deviceId), contains('Caja Á offline'));
        expect(b.names.label(ap.deviceId), contains(ap.deviceId));
        record(
          'D06/D08/D15/D19/D22',
          'Dos almacenes Flutter independientes, altas concurrentes, ACK descartado tras commit, proceso Nest reiniciado con PID distinto, cliente reconstruido y nombre visible desde el otro resolver.',
        );

        // Lose an edit ACK after commit; B is persisted while A is still unacked.
        await a.close();
        a = await client('a', loseEdit: true);
        await a.observe();
        await a.service.personalize('Edición A');
        await a.transport.discarded.future;
        expect(a.transport.lostBody!['custom_name'], 'Edición A');
        await a.gate.pause();
        await a.service.personalize('Alias final B');
        expect((await a.service.read()).displayName, 'Alias final B');
        await a.close();
        await control('/restart');
        a = await client('a');
        await a.observe();
        final finalA = await a.service.read();
        expect(finalA.confirmedProfile!.customName, 'Alias final B');
        expect(finalA.confirmedProfile!.modelSequence, ap.modelSequence);
        expect(finalA.pending, false);
        await b.runtime.publisher.synchronize();
        await b.names.refresh();
        expect(b.names.label(ap.deviceId), contains('Alias final B'));
        record(
          'D11/D12/D16',
          'Edición A confirmada con ACK perdido; B durable, reinicio de cliente y proceso servidor; replay conserva número y publica B sin regresión.',
        );

        // Reinstallation is a file simulation, explicitly not an OS uninstall.
        await b.close();
        b = await client('b');
        await b.observe();
        expect((await b.service.read()).deviceId, bp.deviceId);
        expect(
          (await b.service.read()).confirmedProfile!.modelSequence,
          bp.modelSequence,
        );
        final fresh = await client('reinstalled', store: 'reinstalled-empty');
        await fresh.observe();
        expect((await fresh.service.read()).deviceId, isNot(bp.deviceId));
        expect(
          (await fresh.service.read()).confirmedProfile!.modelSequence,
          '3',
        );
        await fresh.runtime.publisher.synchronize();
        await fresh.names.refresh();
        expect(fresh.names.label(bp.deviceId), contains('Caja B offline'));
        final identityDir = Directory('${root.path}/identity-simulation')
          ..createSync();
        final identity = DeviceIdentityFileStore(
          directoryProvider: () async => identityDir,
        );
        final oldId = await identity.getDeviceId();
        expect(await identity.getDeviceId(), oldId);
        await File(
          '${identityDir.path}/device_identity.txt',
        ).rename('${identityDir.path}/retired-identity.txt');
        expect(await identity.getDeviceId(), isNot(oldId));
        record(
          'D23/D24',
          'Simulación de archivos: conservar soporte conserva perfil/número; destino vacío e identidad nueva recibe #3 y conserva perfil anterior en directorio. DeviceIdentityFileStore real cambia ID al retirar archivo. No reinstalación física ni flujo de enrollment nuevo.',
        );

        // needs_pull with a real issued binding must not reserve a name.
        final gated = await client('gate');
        gated.installation.value = {
          ...gated.installation.value!,
          'phase': 'needs_pull',
        };
        await gated.observe();
        expect(gated.transport.calls, 0);
        expect((await gated.service.read()).confirmedProfile, isNull);
        expect(gated.runtime.publicationStatus, 'needs_pull');
        record(
          'D17/D18',
          'Health HTTP real con binding needs_pull no envía nombres ni reserva; no se registra ningún ID local transitorio. ACK bootstrap sin extensión permanece cubierto por regresiones existentes.',
        );

        // URL change to same server is fenced until binding relocation and new health.
        await a.gate.pause();
        final alternate =
            'http://localhost:${Uri.parse(j['endpoint'] as String).port}';
        a.endpoint.updateFromInput(alternate);
        expect(a.runtime.currentTarget(), isNull);
        await a.names.refresh();
        expect(a.names.label(bp.deviceId), bp.deviceId);
        await a.installation.relocate(alternate);
        a.gate.resume();
        await a.observe();
        expect(
          (await a.service.read()).confirmedProfile!.modelSequence,
          ap.modelSequence,
        );
        await a.names.refresh();
        expect(a.names.label(bp.deviceId), contains('Caja B offline'));
        record(
          'D04/D31',
          'Mismo servidor mediante localhost: target cerrado hasta binding relocate y health nuevo; resolver no atribuye nombres del ámbito anterior; conserva número al reacreditar.',
        );

        final unauthorized = await client('unauthorized');
        await unauthorized.service.personalize('Solo local');
        await unauthorized.observe();
        expect(unauthorized.runtime.currentTarget(), isNull);
        expect(unauthorized.transport.calls, 0);
        final legacy = await client('legacy');
        await legacy.observe();
        final scope = DeviceScope.fromJson(j['scope']);
        final pending = await legacy.runtime.requestLegacyAdoption(scope);
        expect(pending['state'], 'pending');
        expect((await legacy.service.read()).confirmedProfile, isNull);
        final evidence = (await legacy.runtime.legacyAdoptionEvidence())!;
        final extra = <String, Object?>{
          'request_id': evidence['request_id'],
          'device_id': evidence['device_id'],
          'token_hash': evidence['fingerprint'],
          'replace_request_id': null,
        };
        await control('/admin', {
          'action': 'approve_device_profile_adoption',
          'extra': extra,
        });
        await legacy.runtime.checkLegacyAdoption();
        await legacy.runtime.publisher.synchronize();
        expect(
          (await legacy.service.read()).confirmedProfile!.deviceId,
          evidence['device_id'],
        );
        expect(
          (await legacy.service.read()).confirmedProfile!.modelSequence,
          '4',
        );
        final target = legacy.runtime.currentTarget()!;
        final commercial = await http.get(
          Uri.parse('${target.endpoint}/sync/pull?after=0'),
          headers: target.headers,
        );
        expect(commercial.statusCode, isNot(200));
        await control('/admin', {
          'action': 'revoke_device_profile_adoption',
          'extra': extra,
        });
        await legacy.runtime.checkLegacyAdoption();
        expect(legacy.runtime.currentTarget(), isNull);
        record(
          'D25/D26/D27',
          'Binding existente sin bootstrap; legado pending sin reserva, aprobación/revocación por HTTP administrativo real del ensayo con ID/huella contrastados; credencial no permite pull comercial. Sin verificación física de un equipo legado externo.',
        );
        final old = await _Client.create(
          {...j, 'endpoint': j['old_endpoint']},
          'a',
          store: 'old-server',
        );
        clients.add(old);
        await old.service.personalize('Alias local en servidor anterior');
        await old.observe();
        expect(old.runtime.publicationStatus, 'unavailable');
        expect(old.transport.calls, 0);
        expect(
          (await old.service.read()).displayName,
          'Alias local en servidor anterior',
        );
        final commercialOld = await http.get(
          Uri.parse('${j['old_endpoint']}/sync/pull?since=0&limit=100'),
          headers: old.installation.headers,
        );
        expect(commercialOld.statusCode, 200);
        record(
          'D28',
          'Flutter actual contra AppModule anterior ff6f59b compilado: health sin capacidad, alias local, cero peticiones de nombres y pull comercial HTTP autorizado sin bootstrap ni borrado.',
        );
        await control('/snapshot');
      } finally {
        for (final c in clients) {
          await c.close();
        }
        await File(
          '${j['evidence']}/flutter-integracion-casos.json',
        ).writeAsString(const JsonEncoder.withIndent('  ').convert(results));
      }
    },
    skip: fixture == null
        ? 'Opt-in: requires a fresh S5 isolated fixture.'
        : false,
    timeout: const Timeout(Duration(minutes: 4)),
  );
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
  final _ObservedTransport transport;
  final GuardedSyncClient healthClient;
  final SyncHealthService health;
  final DeviceNamesResolver names;
  bool closed = false;
  static Future<_Client> create(
    Map j,
    String key, {
    String? store,
    bool loseRegister = false,
    bool loseEdit = false,
  }) async {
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
    final transport = _ObservedTransport(
      HttpDeviceNamesTransport(gate),
      loseRegister: loseRegister,
      loseEdit: loseEdit,
    );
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

class _ObservedTransport implements DeviceNamesTransport {
  _ObservedTransport(
    this.inner, {
    this.loseRegister = false,
    this.loseEdit = false,
  });
  final DeviceNamesTransport inner;
  final bool loseRegister, loseEdit;
  int calls = 0;
  Map<String, Object?>? lostBody;
  final discarded = Completer<void>();
  @override
  Future<DeviceNamesResponse> send(
    DeviceNamesTarget t,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async {
    calls++;
    final response = await inner.send(t, method, path, body: body);
    if (response.status == 200 &&
        lostBody == null &&
        ((loseRegister && method == 'POST') ||
            (loseEdit && method == 'PATCH'))) {
      lostBody = Map.of(body!);
      discarded.complete();
      throw const SocketException('S5 discarded committed ACK');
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
