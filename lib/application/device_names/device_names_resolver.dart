import 'dart:async';
import 'contracts/validation.dart' as contract;
import 'package:flutter/foundation.dart';
import 'contracts/device_profile.dart';
import 'contracts/device_scope.dart';
import 'device_directory_repository.dart';
import 'device_names_runtime.dart';
import 'device_names_service.dart';
import 'device_own_name.dart';

/// Observable presentation cache. It never registers, reserves or starts HTTP.
/// Administrative readers pass an explicitly accredited scope and no own service.
class DeviceNamesResolver extends ChangeNotifier {
  DeviceNamesResolver({
    required this.directory,
    this.service,
    this.runtime,
    this.scope,
  }) {
    _subscriptions.addAll([
      if (service != null)
        service!.watch().listen(
          (_) => refresh(),
          onError: (Object _) => refresh(),
        ),
      if (runtime != null)
        runtime!.changes.listen((_) {
          // Invalidate synchronously before reading the newly selected destination.
          _own = null;
          _profiles = const {};
          notifyListeners();
          unawaited(refresh());
        }),
    ]);
    unawaited(refresh());
  }
  final DeviceDirectoryRepository directory;
  final DeviceNamesService? service;
  final DeviceNamesRuntime? runtime;
  final DeviceScope? scope;
  final _subscriptions = <StreamSubscription<dynamic>>[];
  Map<String, DeviceProfile> _profiles = const {};
  DeviceOwnName? _own;
  DeviceOwnName? get own => _own;
  String? problem;
  int _revision = 0;
  bool _disposed = false;

  Future<void> refresh() async {
    final revision = ++_revision;
    try {
      final own = await service?.read();
      final accredited =
          scope ?? (own == null ? null : runtime?.directoryScope(own.state));
      final profiles = accredited == null
          ? null
          : await directory.read(accredited);
      if (_disposed || revision != _revision) return;
      _own = own;
      _profiles = {
        for (final p in profiles ?? <DeviceProfile>[]) p.deviceId: p,
      };
      problem = null;
    } catch (_) {
      if (_disposed || revision != _revision) return;
      problem = 'No se pudo leer el nombre guardado. Vuelve a intentar.';
    }
    notifyListeners();
  }

  /// A current label supplied by the authenticated administrative read, never
  /// taken from another destination. Invalid optional labels fall back to IDs.
  static String confirmedLabel(String id, String? name) {
    if (name == null || name == id) return id;
    try {
      contract.text(name, 222);
      return '$name (ID: $id)';
    } catch (_) {
      return id;
    }
  }

  /// Full IDs remain visible even for repeated aliases and unknown historical IDs.
  String label(String id) {
    if (_own?.deviceId == id) {
      final own = _own!;
      return '${own.displayName} (ID: $id)${own.pending
          ? ' · pendiente'
          : own.serverSync
          ? ''
          : ' · local'}';
    }
    final profile = _profiles[id];
    return profile == null ? id : confirmedLabel(id, profile.displayName);
  }

  @override
  void dispose() {
    _disposed = true;
    _revision++;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    super.dispose();
  }
}
