import 'same_device_scope.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';
import '../config/app_config_controller.dart';
import '../sync/models/sync_health_check.dart';
import '../sync/sync_capability_store.dart';
import '../sync/sync_endpoint_config.dart';
import '../sync/sync_installation.dart';
import '../sync/sync_network_gate.dart';
import 'contracts/device_scope.dart';
import 'contracts/validation.dart' as c;
import 'device_adoption_repository.dart';
import 'device_directory_repository.dart';
import 'device_names_publisher.dart';
import 'device_names_service.dart';
import 'device_names_state.dart';
import 'device_names_target.dart';
import 'device_names_transport.dart';
import 'device_profile_adoption.dart';

/// Consumes the existing coordinated health result. Never starts health itself.
class DeviceNamesRuntime {
  DeviceNamesRuntime({
    required this.service,
    required this.transport,
    required this.directory,
    required this.adoptions,
    required this.config,
    required this.endpoint,
    required this.installation,
    required this.gate,
    required this.capabilities,
  }) {
    publisher = DeviceNamesPublisher(
      service: service,
      transport: transport,
      directory: directory,
      target: currentTarget,
      onDirectoryChanged: _notify,
      invalidateCapability: () async {
        final observed = currentTarget();
        if (observed == null) return;
        final records = await capabilities.read(observed.endpoint) ?? [];
        if (currentTarget()?.transportEpoch != observed.transportEpoch) return;
        await capabilities.write(
          observed.endpoint,
          records.where((v) => v != 'device_profiles_v1').toList(),
        );
        if (currentTarget()?.transportEpoch == observed.transportEpoch) {
          _health = null;
        }
      },
    );
    _subscriptions.addAll([
      config.changes.listen((_) => _notify()),
      endpoint.changes.listen((_) => _notify()),
      installation.changes.listen((_) => _notify()),
      gate.changes.listen((_) => _notify()),
    ]);
    service.onLocalChange = publisher.synchronize;
    service.profileIsCurrent = _ownProfileIsCurrent;
    service.effectiveDeviceId = () =>
        (installation.value?['binding'] as Map?)?['device_id'] as String? ??
        service.localDeviceId;
  }
  final _changes = StreamController<void>.broadcast(sync: true);
  final _subscriptions = <StreamSubscription<dynamic>>[];
  Stream<void> get changes => _changes.stream;
  void _notify() {
    if (!_disposed) _changes.add(null);
  }

  /// Read-only accreditation of the cached destination, including offline use.
  DeviceScope? directoryScope(DeviceNamesState state) {
    if (!config.config.isServerSync ||
        installation.needsPull ||
        config.config.initialSyncPending) {
      return null;
    }
    if (_ownProfileIsCurrent(state)) {
      return DeviceScope.fromJson(state.ownership!['scope']);
    }
    final observed = _scope;
    if (observed == null) return null;
    final binding = installation.value?['binding'] as Map?;
    if (binding != null) {
      return installation.value?['phase'] == 'active' &&
              installation.value?['endpoint'] == endpoint.baseUrl &&
              binding['server_instance_id'] == observed.serverInstanceId &&
              binding['generation_id'] == observed.generationId
          ? observed
          : null;
    }
    final adoption = _adoption;
    return adoption != null &&
            adoption.endpoint == endpoint.baseUrl &&
            adoption.deviceId == service.localDeviceId &&
            sameDeviceScope(adoption.scope.toJson(), observed.toJson())
        ? observed
        : null;
  }

  String get viewIdentity => jsonEncode([
    config.mode.storageValue,
    endpoint.revision,
    endpoint.baseUrl,
    installation.value?['phase'],
    (installation.value?['binding'] as Map?)?['device_id'],
    (installation.value?['binding'] as Map?)?['server_instance_id'],
    (installation.value?['binding'] as Map?)?['generation_id'],
    (_health?['device_registry'] as Map?)?['registry_id'],
    _health?['server_instance_id'],
    _health?['generation_id'],
  ]);

  DeviceScope? get legacyScope => installation.value == null ? _scope : null;
  String get publicationStatus {
    if (!config.config.isServerSync) return 'local';
    if (installation.needsPull || config.config.initialSyncPending) {
      return 'needs_pull';
    }
    if (!gate.allowsNetwork) return 'paused';
    if (_healthEndpoint != endpoint.baseUrl ||
        _healthEndpointRevision != endpoint.revision ||
        _health == null) {
      return 'offline';
    }
    if (!((_health?['capabilities'] as List?) ?? []).contains(
      'device_profiles_v1',
    )) {
      return 'unavailable';
    }
    if (_scope == null) return 'unavailable';
    if (currentTarget() == null) return 'authorization';
    return 'ready';
  }

  final DeviceNamesService service;
  final DeviceNamesTransport transport;
  final DeviceDirectoryRepository directory;
  final DeviceAdoptionRepository adoptions;
  final AppConfigController config;
  final SyncEndpointConfig endpoint;
  final SyncInstallation installation;
  final SyncNetworkGate gate;
  final SyncCapabilityStore capabilities;
  late final DeviceNamesPublisher publisher;
  Map<String, Object?>? _health;
  int? _healthEndpointRevision;
  String? _healthEndpoint;
  DeviceProfileAdoption? _adoption;
  Future<void>? _loading;
  int _epoch = 0;
  String? _fingerprint;
  bool _disposed = false;
  Future<void> initialize() => _loading ??= () async {
    await service.load();
    _adoption = await adoptions.read();
    await _quarantineOldOwner();
  }();

  Future<void> observeHealth(
    String observedEndpoint,
    int revision,
    SyncHealthCheck result,
  ) async {
    if (_disposed ||
        endpoint.baseUrl != observedEndpoint ||
        endpoint.revision != revision) {
      return;
    }
    await initialize();
    if (_disposed ||
        endpoint.baseUrl != observedEndpoint ||
        endpoint.revision != revision) {
      return;
    }
    _healthEndpoint = observedEndpoint;
    _healthEndpointRevision = revision;
    try {
      _health = result.isAvailable ? c.obj(jsonDecode(result.body)) : null;
    } catch (_) {
      _health = null;
    }
    await _quarantineOldOwner();
    _notify();
    await publisher.synchronize();
    _notify();
  }

  DeviceScope? get _scope {
    if (_disposed ||
        !config.config.isServerSync ||
        !config.config.setupCompleted ||
        config.config.initialSyncPending ||
        !gate.allowsNetwork ||
        installation.needsPull ||
        _healthEndpoint != endpoint.baseUrl ||
        _healthEndpointRevision != endpoint.revision) {
      return null;
    }
    try {
      final h = _health!, registry = c.obj(h['device_registry']);
      if (!(h['capabilities'] as List).contains('device_profiles_v1') ||
          registry['status'] != 'ready' ||
          registry['contract_version'] != 1) {
        return null;
      }
      if (h['server_mode'] != 'active' &&
          !(h['server_mode'] == 'empty' &&
              h['recovery_enabled'] == false &&
              h['baseline_bootstrap_required'] == false)) {
        return null;
      }
      if (h['active_recovery_id'] != null) return null;
      return DeviceScope.fromJson({
        'registry_id': registry['registry_id'],
        'server_instance_id': h['server_instance_id'],
        'generation_id': h['generation_id'],
      });
    } catch (_) {
      return null;
    }
  }

  Future<void> _quarantineOldOwner() async {
    final current = await service.repository.read();
    final owner = current?.ownership;
    if (owner == null) return;
    final previous = DeviceScope.fromJson(owner['scope']);
    final binding = installation.value?['binding'] as Map?;
    final bindingChanged =
        binding != null &&
        (binding['device_id'] != owner['effective_device_id'] ||
            binding['server_instance_id'] != previous.serverInstanceId ||
            binding['generation_id'] != previous.generationId);
    final observed = _scope;
    final scopeChanged =
        observed != null &&
        !sameDeviceScope(observed.toJson(), previous.toJson());
    if (!bindingChanged && !scopeChanged) return;
    await service.update(
      (state) => state.withValues({
        'ownership': null,
        'queue': <Object?>[],
        'unsent_intent': null,
        'problem': null,
        'quarantine': [
          ...?state.toJson()['quarantine'] as List?,
          if (state.request != null) state.request!.toJson(),
        ],
      }),
    );
  }

  bool _ownProfileIsCurrent(DeviceNamesState state) {
    final owner = state.ownership;
    if (owner == null ||
        installation.needsPull ||
        config.config.initialSyncPending) {
      return false;
    }
    final scope = DeviceScope.fromJson(owner['scope']);
    final binding = installation.value?['binding'] as Map?;
    if (binding != null) {
      if (installation.value?['endpoint'] != endpoint.baseUrl ||
          binding['device_id'] != owner['effective_device_id'] ||
          binding['server_instance_id'] != scope.serverInstanceId ||
          binding['generation_id'] != scope.generationId) {
        return false;
      }
    } else {
      final a = _adoption;
      if (a == null ||
          a.endpoint != endpoint.baseUrl ||
          a.deviceId != owner['effective_device_id'] ||
          !sameDeviceScope(a.scope.toJson(), scope.toJson())) {
        return false;
      }
    }
    // A confirmed own profile remains usable offline, but never crosses a newly
    // observed registry/server/generation. Cache is not authorization to publish.
    if (_health != null &&
        _healthEndpoint == endpoint.baseUrl &&
        _healthEndpointRevision == endpoint.revision) {
      final registry = _health!['device_registry'] as Map?;
      if (_health!['server_instance_id'] != scope.serverInstanceId ||
          _health!['generation_id'] != scope.generationId ||
          (registry != null && registry['registry_id'] != scope.registryId)) {
        return false;
      }
    }
    return true;
  }

  DeviceNamesTarget? currentTarget() {
    final scope = _scope;
    final fingerprint = jsonEncode([
      config.revision,
      config.mode.storageValue,
      endpoint.revision,
      endpoint.baseUrl,
      gate.revision,
      installation.value,
      [
        _health?['server_instance_id'],
        _health?['generation_id'],
        _health?['server_mode'],
        _health?['recovery_enabled'],
        _health?['baseline_bootstrap_required'],
        _health?['active_recovery_id'],
        _health?['capabilities'],
        _health?['device_registry'],
      ],
      _adoption?.toJson(),
    ]);
    if (fingerprint != _fingerprint) {
      _fingerprint = fingerprint;
      _epoch++;
    }
    if (scope == null) return null;
    final binding = installation.value?['binding'] as Map?;
    if (binding != null) {
      if (installation.value?['phase'] != 'active' ||
          installation.value?['endpoint'] != endpoint.baseUrl ||
          binding['server_instance_id'] != scope.serverInstanceId ||
          binding['generation_id'] != scope.generationId ||
          _health?['server_mode'] != 'active') {
        return null;
      }
      return DeviceNamesTarget(
        endpoint: endpoint.baseUrl,
        scope: scope,
        deviceId: binding['device_id'] as String,
        transportEpoch: _epoch,
        headers: installation.headers,
      );
    }
    final adoption = _adoption;
    if (adoption == null ||
        !adoption.approved ||
        adoption.deviceId != service.localDeviceId ||
        adoption.endpoint != endpoint.baseUrl ||
        !sameDeviceScope(adoption.scope.toJson(), scope.toJson())) {
      return null;
    }
    return DeviceNamesTarget(
      endpoint: endpoint.baseUrl,
      scope: scope,
      deviceId: adoption.deviceId,
      transportEpoch: _epoch,
      headers: adoption.headers,
    );
  }

  /// Explicit support action: caller verifies the expected scope on the actual team.
  /// Creates/retries only a pending request; it never approves or bootstraps.
  Future<Map<String, Object?>> requestLegacyAdoption(
    DeviceScope verifiedScope, {
    bool renew = false,
  }) async {
    await initialize();
    final scope = _scope;
    if (scope == null ||
        installation.value != null ||
        !sameDeviceScope(scope.toJson(), verifiedScope.toJson())) {
      throw StateError('Destino no verificado para adopción de perfil.');
    }
    var adoption = _adoption;
    if (renew ||
        adoption == null ||
        !sameDeviceScope(adoption.scope.toJson(), scope.toJson()) ||
        adoption.deviceId != service.localDeviceId) {
      final random = Random.secure();
      final secret = List.generate(
        32,
        (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0'),
      ).join();
      adoption = DeviceProfileAdoption.fromJson({
        'request_id': const Uuid().v4(),
        'scope': scope.toJson(),
        'device_id': service.localDeviceId,
        'secret': secret,
        'state': 'local',
        'expires_at': null,
        'endpoint': endpoint.baseUrl,
      });
      await adoptions.write(adoption);
      _adoption = adoption;
    }
    if (adoption.endpoint != endpoint.baseUrl) {
      // The support caller explicitly verified this same scope at the new URL.
      adoption = DeviceProfileAdoption.fromJson({
        ...adoption.toJson(),
        'endpoint': endpoint.baseUrl,
      });
      await adoptions.write(adoption);
      _adoption = adoption;
    }
    return _adoptionCall(
      adoption,
      'POST',
      '/sync/device-profile-adoptions',
      body: adoption.request,
    );
  }

  Future<Map<String, Object?>?> legacyAdoptionEvidence() async {
    await initialize();
    final a = _adoption;
    if (a == null) return null;
    return {
      'request_id': a.requestId,
      'device_id': a.deviceId,
      'scope': a.scope.toJson(),
      'fingerprint': sha256.convert(utf8.encode(a.secret)).toString(),
      'state': a.state,
      'expires_at': a.expiresAt?.toUtc().toIso8601String(),
    };
  }

  Future<Map<String, Object?>> checkLegacyAdoption() async {
    await initialize();
    final a = _adoption;
    if (a == null) throw StateError('No hay una solicitud de adopción.');
    return _adoptionCall(
      a,
      'GET',
      '/sync/device-profile-adoptions/${a.requestId}',
    );
  }

  Future<Map<String, Object?>> _adoptionCall(
    DeviceProfileAdoption a,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async {
    if (_scope == null ||
        installation.value != null ||
        a.endpoint != endpoint.baseUrl ||
        !sameDeviceScope(a.scope.toJson(), _scope!.toJson())) {
      throw StateError('Adopción suspendida por destino o autorización.');
    }
    currentTarget();
    final epoch = _epoch;
    final t = DeviceNamesTarget(
      endpoint: endpoint.baseUrl,
      scope: a.scope,
      deviceId: a.deviceId,
      transportEpoch: epoch,
      headers: a.headers,
    );
    final response = await transport.send(t, method, path, body: body);
    currentTarget();
    if (_epoch != epoch || _scope == null) {
      throw StateError('Respuesta de adopción antigua.');
    }
    if (response.status != 200) {
      throw StateError('Adopción no confirmada (HTTP ${response.status}).');
    }
    final j = c.obj(response.body);
    c.version(j['contract_version']);
    if (j['request_id'] != a.requestId ||
        j['device_id'] != a.deviceId ||
        !sameDeviceScope(j['scope'], a.scope.toJson()) ||
        !['pending', 'approved', 'revoked', 'expired'].contains(j['state'])) {
      c.fail();
    }
    final updated = DeviceProfileAdoption.fromJson({
      ...a.toJson(),
      'state': j['state'],
      'expires_at': j['expires_at'],
    });
    await adoptions.write(updated);
    _adoption = updated;
    _notify();
    if (updated.approved) unawaited(publisher.synchronize());
    return {
      'request_id': a.requestId,
      'device_id': a.deviceId,
      'scope': a.scope.toJson(),
      'fingerprint': sha256.convert(utf8.encode(a.secret)).toString(),
      'state': updated.state,
      'expires_at': j['expires_at'],
    };
  }

  Future<void> dispose() async {
    _disposed = true;
    for (final subscription in _subscriptions) {
      await subscription.cancel();
    }
    await _changes.close();
    service.onLocalChange = null;
    service.profileIsCurrent = null;
    service.effectiveDeviceId = null;
    await publisher.dispose();
  }
}
