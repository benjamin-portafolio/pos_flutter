import 'dart:async';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import '../../application/device_names/device_information.dart';
import '../../application/device_names/contracts/device_metadata.dart';
import '../../application/device_names/contracts/validation.dart' as contract;

class PluginDeviceInformation implements DeviceInformation {
  PluginDeviceInformation({
    DeviceInfoPlugin? plugin,
    TargetPlatform? platform,
    this.timeout = const Duration(seconds: 2),
  }) : _plugin = plugin ?? DeviceInfoPlugin(),
       _platform = platform ?? defaultTargetPlatform;
  final DeviceInfoPlugin _plugin;
  final TargetPlatform _platform;
  final Duration timeout;

  String get _wirePlatform => kIsWeb
      ? 'unknown'
      : switch (_platform) {
          TargetPlatform.android => 'android',
          TargetPlatform.iOS => 'ios',
          TargetPlatform.macOS => 'macos',
          TargetPlatform.windows => 'windows',
          _ => 'unknown',
        };

  @override
  Future<DeviceMetadata> read() async {
    try {
      return await _read().timeout(timeout);
    } catch (_) {
      return _metadata();
    }
  }

  String? _safe(Object? value, int limit) {
    try {
      return contract.metadataText(value, limit);
    } catch (_) {
      return null;
    }
  }

  DeviceMetadata _metadata([Object? maker, Object? code, Object? label]) =>
      DeviceMetadata.fromJson({
        'platform': _wirePlatform,
        'manufacturer': _safe(maker, 80),
        'model_code': _safe(code, 120),
        'model_label': _safe(label, 120),
      });

  Future<DeviceMetadata> _read() async {
    switch (_wirePlatform) {
      case 'android':
        final d = await _plugin.androidInfo;
        return _metadata(d.manufacturer, d.model, d.model);
      case 'ios':
        final d = await _plugin.iosInfo;
        return d.isPhysicalDevice
            ? _metadata('Apple', d.utsname.machine, d.modelName)
            : _metadata('Apple');
      case 'macos':
        final d = await _plugin.macOsInfo;
        return _metadata('Apple', d.model, d.modelName);
      default:
        // 11.5.0 has no Windows OEM model. productName is an OS name.
        // Unsupported runners also expose no hardware or user identifiers.
        return _metadata();
    }
  }
}
