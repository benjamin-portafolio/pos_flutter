import 'dart:async';
import 'package:device_info_plus/device_info_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/data/device_names/plugin_device_information.dart';

void main() {
  test(
    'Windows never queries OS/productName/computerName as OEM model',
    () async {
      final plugin = _Info();
      final m = await PluginDeviceInformation(
        platform: TargetPlatform.windows,
        plugin: plugin,
      ).read();
      expect(m.toJson(), {
        'platform': 'windows',
        'manufacturer': null,
        'model_code': null,
        'model_label': null,
      });
      expect(plugin.calls, 0);
    },
  );
  test(
    'Android uses minimum fields and nulls invalid fields separately',
    () async {
      final plugin = _Info();
      final m = await PluginDeviceInformation(
        platform: TargetPlatform.android,
        plugin: plugin,
      ).read();
      expect(m.manufacturer, isNull);
      expect(m.modelCode, 'SM-X110');
      expect(m.modelLabel, 'SM-X110');
    },
  );
  test(
    'iOS simulator has no architecture model code; physical uses utsname/modelName',
    () async {
      final plugin = _Info();
      final simulator = await PluginDeviceInformation(
        platform: TargetPlatform.iOS,
        plugin: plugin,
      ).read();
      expect(simulator.manufacturer, 'Apple');
      expect(simulator.modelCode, isNull);
      expect(simulator.modelLabel, isNull);
      plugin.physical = true;
      final physical = await PluginDeviceInformation(
        platform: TargetPlatform.iOS,
        plugin: plugin,
      ).read();
      expect(physical.modelCode, 'iPad14,1');
      expect(physical.modelLabel, 'iPad mini');
    },
  );
  test(
    'plugin timeout/exceptions and unsupported Linux retain explicit fallback',
    () async {
      final plugin = _Info()..hang = true;
      final m = await PluginDeviceInformation(
        platform: TargetPlatform.android,
        plugin: plugin,
        timeout: const Duration(milliseconds: 2),
      ).read();
      expect(m.platform, 'android');
      expect(m.modelCode, isNull);
      final linux = await PluginDeviceInformation(
        platform: TargetPlatform.linux,
        plugin: plugin,
      ).read();
      expect(linux.platform, 'unknown');
      plugin.hang = false;
      plugin.failure = true;
      expect(
        (await PluginDeviceInformation(
          platform: TargetPlatform.macOS,
          plugin: plugin,
        ).read()).modelCode,
        isNull,
      );
    },
  );
}

class _Info extends DeviceInfoPlugin {
  int calls = 0;
  bool hang = false, physical = false, failure = false;
  @override
  Future<AndroidDeviceInfo> get androidInfo async {
    calls++;
    if (hang) return Completer<AndroidDeviceInfo>().future;
    return AndroidDeviceInfo.fromMap({
      'version': <String, dynamic>{
        'codename': 'REL',
        'incremental': '1',
        'release': '14',
        'sdkInt': 34,
      },
      'manufacturer': 'bad\nvalue',
      'model': 'SM-X110',
      'board': '',
      'bootloader': '',
      'brand': '',
      'device': '',
      'display': '',
      'fingerprint': '',
      'hardware': '',
      'host': '',
      'id': '',
      'product': '',
      'tags': '',
      'type': '',
      'isPhysicalDevice': true,
      'supported32BitAbis': <String>[],
      'supported64BitAbis': <String>[],
      'supportedAbis': <String>[],
      'systemFeatures': <String>[],
      'isLowRamDevice': false,
      'physicalRamSize': 0,
      'availableRamSize': 0,
      'freeDiskSize': 0,
      'totalDiskSize': 0,
      'serialNumber': 'ignored',
    });
  }

  @override
  Future<IosDeviceInfo> get iosInfo async {
    calls++;
    return IosDeviceInfo.fromMap({
      'name': 'User private name',
      'systemName': 'iOS',
      'systemVersion': '18',
      'model': 'iPad',
      'modelName': 'iPad mini',
      'localizedModel': 'iPad',
      'isPhysicalDevice': physical,
      'isiOSAppOnMac': false,
      'physicalRamSize': 0,
      'availableRamSize': 0,
      'freeDiskSize': 0,
      'totalDiskSize': 0,
      'utsname': {
        'sysname': '',
        'nodename': '',
        'release': '',
        'version': '',
        'machine': physical ? 'iPad14,1' : 'arm64',
      },
    });
  }

  @override
  Future<MacOsDeviceInfo> get macOsInfo async {
    calls++;
    throw StateError('plugin unavailable');
  }
}
