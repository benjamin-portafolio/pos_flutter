import 'dart:async';
import 'device_information.dart';
import 'device_names_repository.dart';
import 'device_names_state.dart';
import 'device_own_name.dart';
import 'contracts/validation.dart' as c;

class DeviceNamesService {
  DeviceNamesService({
    required this.repository,
    required this.information,
    required this.localDeviceId,
    required this.isServerSync,
  });
  final DeviceNamesRepository repository;
  final DeviceInformation information;
  final String localDeviceId;
  final bool Function() isServerSync;
  final _changes = StreamController<DeviceOwnName>.broadcast();
  Future<void>? _loading;
  Future<void> Function()? onLocalChange;
  bool Function(DeviceNamesState)? profileIsCurrent;
  String Function()? effectiveDeviceId;
  DeviceOwnName _view(DeviceNamesState s) => DeviceOwnName(
    s,
    serverSync: isServerSync(),
    profileIsCurrent: profileIsCurrent?.call(s) ?? true,
    effectiveDeviceId: effectiveDeviceId?.call(),
  );
  bool _disposed = false;

  Future<void> load() =>
      _loading ??= _load().catchError((Object error, StackTrace stack) {
        _loading = null;
        Error.throwWithStackTrace(error, stack);
      });
  Future<void> _load() async {
    final old = await repository.read();
    if (old == null || old.localDeviceId != localDeviceId) {
      final metadata = await information.read();
      await repository.update(
        (s) => s != null && s.localDeviceId == localDeviceId
            ? s
            : DeviceNamesState.initial(
                localDeviceId,
                metadata,
              ).withValues({'local_warning': repository.recoveryProblem}),
      );
    }
    if (!isServerSync()) {
      await update(
        (s) => s.withValues({
          'ownership': null,
          'queue': <Object?>[],
          'unsent_intent': null,
          'quarantine': [
            ...?s.toJson()['quarantine'] as List?,
            if (s.request != null) s.request!.toJson(),
          ],
        }),
      );
    }
  }

  Future<DeviceOwnName> read() async {
    await load();
    return _view((await repository.read())!);
  }

  Stream<DeviceOwnName> watch() => Stream<DeviceOwnName>.multi((controller) {
    var initializing = true;
    final buffered = <DeviceOwnName>[];
    final subscription = _changes.stream.listen((value) {
      if (initializing) {
        buffered.add(value);
      } else {
        controller.add(value);
      }
    });
    read().then(
      (initial) {
        controller.add(initial);
        initializing = false;
        for (final value in buffered) {
          if (BigInt.parse(value.state.writeRevision) >
              BigInt.parse(initial.state.writeRevision)) {
            controller.add(value);
          }
        }
        buffered.clear();
      },
      onError: (Object error, StackTrace stack) {
        controller.addError(error, stack);
      },
    );
    controller.onCancel = subscription.cancel;
  });

  Future<DeviceOwnName> personalize(String? value) async {
    final normalized = c.alias(value);
    await load();
    final s = await update((s) {
      final revision = nextDeviceRevision(s.localRevision);
      return s.withValues({
        'local_alias': normalized,
        'local_revision': revision,
        'problem': null,
        'local_warning': null,
        'rebase_count': 0,
        if (!isServerSync()) ...{
          'ownership': null,
          'queue': <Object?>[],
          'quarantine': [
            ...?s.toJson()['quarantine'] as List?,
            if (s.request != null) s.request!.toJson(),
          ],
        },
        'unsent_intent': isServerSync()
            ? {'local_revision': revision, 'custom_name': normalized}
            : null,
      });
    });
    if (isServerSync()) {
      final publication = onLocalChange?.call();
      if (publication != null) unawaited(publication.catchError((Object _) {}));
    }
    return _view(s);
  }

  Future<DeviceOwnName> reset() => personalize(null);

  /// Used by the technical publisher; never holds a lock over HTTP.
  Future<DeviceNamesState> update(
    DeviceNamesState Function(DeviceNamesState) change,
  ) async {
    final next = await repository.update((s) => change(s!));
    if (!_disposed) {
      _changes.add(_view(next));
    }
    return next;
  }

  Future<void> dispose() async {
    _disposed = true;
    onLocalChange = null;
    await _changes.close();
  }
}
