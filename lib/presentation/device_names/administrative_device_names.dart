import 'dart:convert';
import 'package:flutter/material.dart';
import '../../application/device_names/contracts/device_scope.dart';
import '../../application/device_names/device_directory_repository.dart';
import '../../application/device_names/device_names_runtime.dart';
import '../../core/di/injection.dart';
import '../../application/device_names/device_names_resolver.dart';
import 'device_names_builder.dart';

/// Uses only the scope returned by the authenticated administrative destination.
/// Never falls back to the operational destination or uses its own pending alias.
class AdministrativeDeviceNames extends StatefulWidget {
  const AdministrativeDeviceNames({
    super.key,
    required this.snapshot,
    required this.builder,
    this.directory,
  });
  final Map<String, Object?>? snapshot;
  final DeviceDirectoryRepository? directory;
  final Widget Function(BuildContext, String Function(String)) builder;
  @override
  State<AdministrativeDeviceNames> createState() =>
      _AdministrativeDeviceNamesState();
}

class _AdministrativeDeviceNamesState extends State<AdministrativeDeviceNames> {
  DeviceNamesResolver? _resolver;
  String? _key;
  @override
  void initState() {
    super.initState();
    _update();
  }

  @override
  void didUpdateWidget(covariant AdministrativeDeviceNames oldWidget) {
    super.didUpdateWidget(oldWidget);
    _update();
  }

  void _update() {
    final raw = widget.snapshot?['device_names_scope'];
    final key = jsonEncode([
      raw,
      widget.snapshot?['server_instance_id'],
      widget.snapshot?['generation_id'],
    ]);
    if (_key == key) return;
    _key = key;
    _resolver?.dispose();
    _resolver = null;
    try {
      if (raw == null) return;
      final scope = DeviceScope.fromJson(raw);
      if (scope.serverInstanceId != widget.snapshot?['server_instance_id'] ||
          scope.generationId != widget.snapshot?['generation_id']) {
        return;
      }
      final directory =
          widget.directory ??
          (getIt.isRegistered<DeviceDirectoryRepository>()
              ? getIt<DeviceDirectoryRepository>()
              : null);
      if (directory == null) return;
      _resolver = DeviceNamesResolver(
        directory: directory,
        scope: scope,
        runtime: getIt.isRegistered<DeviceNamesRuntime>()
            ? getIt<DeviceNamesRuntime>()
            : null,
      );
    } catch (_) {
      /* Unknown/unaccredited destination uses exact IDs. */
    }
  }

  @override
  void dispose() {
    _resolver?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => _resolver == null
      ? widget.builder(context, (id) => id)
      : DeviceNamesBuilder(resolver: _resolver, builder: widget.builder);
}
