import 'package:flutter/material.dart';
import '../../core/di/injection.dart';
import '../../application/device_names/device_names_resolver.dart';

class DeviceNamesBuilder extends StatelessWidget {
  const DeviceNamesBuilder({super.key, required this.builder, this.resolver});
  final Widget Function(BuildContext, String Function(String)) builder;
  final DeviceNamesResolver? resolver;
  @override
  Widget build(BuildContext context) {
    final names =
        resolver ??
        (getIt.isRegistered<DeviceNamesResolver>()
            ? getIt<DeviceNamesResolver>()
            : null);
    if (names == null) return builder(context, (id) => id);
    return ListenableBuilder(
      listenable: names,
      builder: (context, _) => builder(context, names.label),
    );
  }
}
