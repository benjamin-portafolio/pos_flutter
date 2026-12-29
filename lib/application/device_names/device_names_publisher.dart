import 'same_device_scope.dart';
import 'dart:async';
import 'dart:math';
import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:uuid/uuid.dart';
import 'compare_device_ids.dart';
import 'contracts/device_confirmation.dart';
import 'contracts/device_directory.dart';
import 'contracts/device_error.dart';
import 'contracts/device_profile.dart';
import 'contracts/validation.dart' as c;
import 'device_directory_repository.dart';
import 'device_name_request.dart';
import 'device_names_response.dart';
import 'device_names_service.dart';
import 'device_names_state.dart';
import 'device_names_target.dart';
import 'device_names_transport.dart';

/// Serializes technical HTTP, leaving local edits free to commit while awaiting ACK.
class DeviceNamesPublisher {
  DeviceNamesPublisher({
    required this.service,
    required this.transport,
    required this.directory,
    required this.target,
    required this.invalidateCapability,
    this.retryEnabled = true,
    this.onDirectoryChanged,
  });
  final DeviceNamesService service;
  final DeviceNamesTransport transport;
  final DeviceDirectoryRepository directory;
  final DeviceNamesTarget? Function() target;
  final Future<void> Function() invalidateCapability;
  final bool retryEnabled;
  final void Function()? onDirectoryChanged;
  Future<void>? _running;
  bool _again = false, _disposed = false;
  int _failures = 0;
  Timer? _retry;
  String? _suspendedAuthorization;
  int? _verifiedEpoch;

  bool _current(DeviceNamesTarget t) {
    final now = target();
    return !_disposed &&
        now != null &&
        now.transportEpoch == t.transportEpoch &&
        now.endpoint == t.endpoint &&
        now.deviceId == t.deviceId &&
        sameDeviceScope(now.scope.toJson(), t.scope.toJson());
  }

  void _check(DeviceNamesTarget t) {
    if (!_current(t)) throw const _StaleDeviceResponse();
  }

  String _authorization(DeviceNamesTarget t) {
    final keys = t.headers.keys.toList()..sort();
    return sha256
        .convert(
          utf8.encode(
            jsonEncode([
              t.deviceId,
              t.scope.toJson(),
              {for (final key in keys) key: t.headers[key]},
            ]),
          ),
        )
        .toString();
  }

  Future<void> synchronize({bool retryExplicitly = false}) {
    if (_disposed) return Future.value();
    _retry?.cancel();
    if (retryExplicitly) {
      _suspendedAuthorization = null;
      _failures = 0;
    }
    if (_running != null) {
      _again = true;
      return _running!;
    }
    _running = _run().whenComplete(() => _running = null);
    return _running!;
  }

  Future<void> _run() async {
    do {
      _again = false;
      final t = target();
      if (t == null || _suspendedAuthorization == _authorization(t)) return;
      try {
        await service.load();
        _check(t);
        final local = await service.repository.read();
        final sameOwner =
            local?.ownership?['effective_device_id'] == t.deviceId &&
            sameDeviceScope(local?.ownership?['scope'], t.scope.toJson());
        final context = local?.toJson()['problem_context'];
        if (local?.problem != null &&
            ((sameOwner && context == null) || context == _authorization(t)) &&
            local!.toJson()['problem_retryable'] != true &&
            ![
              'network',
              'server_recovering',
              'registry_unavailable',
              'directory_changed',
              'cursor_expired',
            ].contains(local.problem)) {
          return;
        }
        if (local?.problem != null) {
          await service.update(
            (s) => s.withValues({'problem': null, 'problem_context': null}),
          );
        }
        if (_verifiedEpoch != t.transportEpoch) {
          await _readOwn(t);
          _verifiedEpoch = t.transportEpoch;
        }
        while (_current(t)) {
          final s = (await service.repository.read())!;
          if (s.problem != null && s.problem != 'network') break;
          final request = s.request ?? await _createRequest(t, s);
          if (request == null) break;
          await _sendRequest(t, request);
        }
        _check(t);
        await _downloadDirectory(t);
        _failures = 0;
      } on _StaleDeviceResponse {
        if (_again) continue;
        return;
      } on _DevicePublicationFailure catch (e) {
        if (!_current(t)) return;
        await service.update((s) {
          _check(t);
          return s.withValues({
            'problem': e.code,
            'problem_context': _authorization(t),
            'problem_retryable': e.transient,
          });
        });
        if (e.suspend) _suspendedAuthorization = _authorization(t);
        if (e.transient) _scheduleRetry(e.retryAfter);
        return;
      } on c.ContractError {
        if (!_current(t)) return;
        await service.update((s) {
          _check(t);
          return s.withValues({
            'problem': 'invalid_response',
            'problem_context': _authorization(t),
          });
        });
        return;
      } catch (_) {
        if (!_current(t)) return;
        await service.update((s) {
          _check(t);
          return s.withValues({'problem': 'network'});
        });
        _scheduleRetry(null);
        return;
      }
    } while (_again && !_disposed);
  }

  Future<void> retry() async {
    await service.update(
      (s) => s.withValues({'problem': null, 'rebase_count': 0}),
    );
    await synchronize(retryExplicitly: true);
  }

  Future<DeviceNamesResponse> _http(
    DeviceNamesTarget t,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async {
    _check(t);
    final r = await transport.send(t, method, path, body: body);
    _check(t);
    return r;
  }

  Future<Never> _error(DeviceNamesResponse r, {String? requestId}) async {
    if (r.status == 404 || r.status == 405) {
      DeviceError? error;
      try {
        error = DeviceError.fromJson(r.body);
      } catch (_) {
        /* Old server. */
      }
      if (error?.code != 'profile_not_found') {
        await invalidateCapability();
        throw const _DevicePublicationFailure('unsupported_server');
      }
    }
    DeviceError e;
    try {
      e = DeviceError.fromJson(r.body);
    } catch (_) {
      throw _DevicePublicationFailure(
        'invalid_response',
        transient: r.status >= 500 || r.status == 429,
        retryAfter: r.retryAfterSeconds,
      );
    }
    if (requestId != null && e.requestId != requestId) {
      throw const _DevicePublicationFailure('uncorrelated_error');
    }
    final transient =
        r.status == 429 ||
        (r.status >= 500 &&
            ![
              'incompatible_schema',
              'counter_exhausted',
              'registry_unavailable',
            ].contains(e.code)) ||
        e.code == 'server_recovering';
    throw _DevicePublicationFailure(
      e.code,
      transient: transient,
      suspend: [401, 403].contains(r.status),
      retryAfter: r.retryAfterSeconds ?? e.retryAfterSeconds,
    );
  }

  Future<void> _readOwn(DeviceNamesTarget t) async {
    final r = await _http(t, 'GET', '/sync/devices/self');
    DeviceProfile? p;
    if (r.status == 200) {
      p = DeviceProfile.fromJson(r.body);
      _validateProfile(t, p);
    } else {
      DeviceError? e;
      try {
        e = DeviceError.fromJson(r.body);
      } catch (_) {
        /* old server */
      }
      if (r.status != 404 || e?.code != 'profile_not_found') await _error(r);
    }
    _check(t);
    await service.update((s) {
      _check(t);
      final sameOwner =
          s.ownership?['effective_device_id'] == t.deviceId &&
          sameDeviceScope(s.ownership?['scope'], t.scope.toJson());
      final known = sameOwner ? s.profile : null;
      final merged = _newer(known, p);
      final hasChoice = s.localRevision != '1';
      return s.withValues({
        'ownership': {
          'effective_device_id': t.deviceId,
          'scope': t.scope.toJson(),
          'confirmed_profile': merged?.toJson(),
        },
        if (!sameOwner) 'queue': <Object?>[],
        if (!sameOwner)
          'quarantine': [
            ...?s.toJson()['quarantine'] as List?,
            if (s.request != null) s.request!.toJson(),
          ],
        if (!sameOwner)
          'unsent_intent': hasChoice
              ? {'local_revision': s.localRevision, 'custom_name': s.localAlias}
              : null,
        if (!hasChoice &&
            s.intent == null &&
            s.request == null &&
            merged != null)
          'local_alias': merged.customName,
        'problem': null,
      });
    });
  }

  DeviceProfile? _newer(DeviceProfile? known, DeviceProfile? incoming) {
    if (incoming == null) return known;
    if (known != null &&
        BigInt.parse(known.profileRevision) >
            BigInt.parse(incoming.profileRevision)) {
      return known;
    }
    return incoming;
  }

  void _validateProfile(DeviceNamesTarget t, DeviceProfile p) {
    if (p.deviceId != t.deviceId ||
        !sameDeviceScope(p.scope.toJson(), t.scope.toJson())) {
      throw const _DevicePublicationFailure('uncorrelated_profile');
    }
  }

  Future<DeviceNameRequest?> _createRequest(
    DeviceNamesTarget t,
    DeviceNamesState state,
  ) async {
    if (state.profile != null && state.intent == null) return null;
    final next = await service.update((s) {
      _check(t);
      if (s.request != null || (s.profile != null && s.intent == null)) {
        return s;
      }
      final operation = s.profile == null ? 'register' : 'edit';
      final requestId = const Uuid().v4();
      final body = <String, Object?>{
        'contract_version': 1,
        'request_id': requestId,
        'local_revision': s.localRevision,
        'scope': t.scope.toJson(),
        if (operation == 'register') 'metadata': s.metadata.toJson(),
        if (operation == 'edit') ...{
          'expected_profile_revision': s.profile!.profileRevision,
          'custom_name': s.localAlias,
        },
      };
      final q = DeviceNameRequest.fromJson({
        'operation': operation,
        'request_id': requestId,
        'local_revision': s.localRevision,
        'scope': t.scope.toJson(),
        'effective_device_id': t.deviceId,
        'body': body,
        'state': 'queued',
      });
      return s.withValues({
        'queue': [q.toJson()],
      });
    });
    return next.request;
  }

  Future<void> _sendRequest(
    DeviceNamesTarget t,
    DeviceNameRequest request,
  ) async {
    final s = await service.update((s) {
      _check(t);
      if (s.request?.requestId != request.requestId) {
        throw const _StaleDeviceResponse();
      }
      return s.withValues({
        'queue': [request.sent.toJson()],
        'problem': null,
      });
    });
    final sent = s.request!;
    final r = await _http(
      t,
      sent.operation == 'register' ? 'POST' : 'PATCH',
      sent.operation == 'register'
          ? '/sync/devices/self/register'
          : '/sync/devices/self',
      body: sent.body,
    );
    if (r.status != 200) {
      DeviceError? e;
      try {
        e = DeviceError.fromJson(r.body);
      } catch (_) {
        /* checked by _error */
      }
      if (e?.requestId == sent.requestId && e?.code == 'revision_conflict') {
        // GET is required even when the error includes a current_profile.
        await _readOwn(t);
        await service.update((s) {
          _check(t);
          if (s.request?.requestId != sent.requestId) {
            throw const _StaleDeviceResponse();
          }
          final latest = s.intent?['local_revision'] == sent.localRevision;
          final exhausted = latest && s.rebaseCount >= 1;
          return s.withValues({
            'queue': <Object?>[],
            if (latest) 'rebase_count': 1,
            'problem': exhausted ? 'revision_conflict' : null,
          });
        });
        return;
      }
      if (e?.requestId == sent.requestId &&
          e?.code == 'profile_not_found' &&
          sent.operation == 'edit') {
        await service.update(
          (s) => s.withValues({
            'queue': <Object?>[],
            'ownership': {...s.ownership!, 'confirmed_profile': null},
          }),
        );
        return;
      }
      await _error(r, requestId: sent.requestId);
    }
    final ack = DeviceConfirmation.fromJson(r.body);
    if (ack.requestId != sent.requestId ||
        ack.localRevision != sent.localRevision) {
      throw const _DevicePublicationFailure('uncorrelated_ack');
    }
    _validateProfile(t, ack.profile);
    if (sent.operation == 'edit' &&
        ack.profile.customName != sent.body['custom_name']) {
      throw const _DevicePublicationFailure('uncorrelated_ack');
    }
    await service.update((s) {
      _check(t);
      if (s.request?.requestId != sent.requestId) {
        throw const _StaleDeviceResponse();
      }
      final profile = _newer(s.profile, ack.profile)!;
      final completes =
          sent.operation == 'edit' &&
          s.intent?['local_revision'] == sent.localRevision &&
          profile.customName == sent.body['custom_name'];
      return s.withValues({
        'queue': <Object?>[],
        'ownership': {...s.ownership!, 'confirmed_profile': profile.toJson()},
        if (completes) 'unsent_intent': null,
        if (sent.operation == 'register' &&
            s.intent == null &&
            s.localRevision == '1')
          'local_alias': profile.customName,
        'problem': null,
      });
    });
  }

  Future<void> _downloadDirectory(DeviceNamesTarget t) async {
    final items = <DeviceProfile>[], cursors = <String>{};
    String? cursor, revision, last;
    for (var restarts = 0; ;) {
      final path =
          '/sync/devices?limit=100${cursor == null ? '' : '&cursor=${Uri.encodeQueryComponent(cursor)}'}';
      final r = await _http(t, 'GET', path);
      if (r.status != 200) {
        DeviceError? e;
        try {
          e = DeviceError.fromJson(r.body);
        } catch (_) {
          /* _error */
        }
        if (['directory_changed', 'cursor_expired'].contains(e?.code) &&
            restarts++ < 1) {
          items.clear();
          cursors.clear();
          cursor = null;
          revision = null;
          last = null;
          continue;
        }
        await _error(r);
      }
      final page = DeviceDirectory.fromJson(r.body);
      if (!sameDeviceScope(page.scope.toJson(), t.scope.toJson()) ||
          (revision != null && revision != page.directoryRevision)) {
        throw const _DevicePublicationFailure('invalid_directory');
      }
      revision = page.directoryRevision;
      for (final p in page.items) {
        if (last != null && compareDeviceIds(last, p.deviceId) >= 0) {
          throw const _DevicePublicationFailure('invalid_directory');
        }
        last = p.deviceId;
        items.add(p);
      }
      cursor = page.nextCursor;
      if (cursor == null) {
        _check(t);
        await directory.publish(t.scope, revision, items);
        _check(t);
        onDirectoryChanged?.call();
        return;
      }
      if (!cursors.add(cursor)) {
        throw const _DevicePublicationFailure('invalid_directory');
      }
    }
  }

  void _scheduleRetry(int? seconds) {
    if (!retryEnabled || _disposed) return;
    final base = pow(2, min(_failures++, 6)).toInt().clamp(1, 60);
    final delay = seconds == null
        ? Duration(milliseconds: base * 1000 + Random().nextInt(501))
        : Duration(seconds: seconds.clamp(0, 300));
    _retry?.cancel();
    _retry = Timer(delay, () => unawaited(synchronize()));
  }

  Future<void> dispose() async {
    _disposed = true;
    _retry?.cancel();
    await _running;
    transport.close();
  }
}

class _StaleDeviceResponse implements Exception {
  const _StaleDeviceResponse();
}

class _DevicePublicationFailure implements Exception {
  const _DevicePublicationFailure(
    this.code, {
    this.transient = false,
    this.suspend = false,
    this.retryAfter,
  });
  final String code;
  final bool transient, suspend;
  final int? retryAfter;
}
