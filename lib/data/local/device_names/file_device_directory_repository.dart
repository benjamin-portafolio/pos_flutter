import '../../../application/device_names/same_device_scope.dart';
import '../../../application/device_names/compare_device_ids.dart';
import 'dart:io';
import '../../../application/device_names/contracts/device_profile.dart';
import '../../../application/device_names/contracts/device_scope.dart';
import '../../../application/device_names/contracts/validation.dart' as c;
import '../../../application/device_names/device_directory_repository.dart';
import 'durable_device_file.dart';

class FileDeviceDirectoryRepository implements DeviceDirectoryRepository {
  FileDeviceDirectoryRepository(this.directory);
  final Directory directory;
  DurableDeviceFile _file(DeviceScope scope) => DurableDeviceFile(
    File('${directory.path}/device_directory.${scope.registryId}.v1.json'),
    validate: _validate,
  );
  void _validate(Map<String, Object?> j) {
    if (j['file_version'] != 1) c.fail();
    final scope = DeviceScope.fromJson(j['scope']);
    c.decimal(j['directory_revision'], true);
    final list = j['items'];
    if (list is! List) c.fail();
    String? last;
    for (final raw in list) {
      final p = DeviceProfile.fromJson(raw);
      if (!sameDeviceScope(p.scope.toJson(), scope.toJson()) ||
          (last != null && compareDeviceIds(last, p.deviceId) >= 0)) {
        c.fail();
      }
      last = p.deviceId;
    }
    if (list.isNotEmpty && j['directory_revision'] == '0') c.fail();
  }

  @override
  Future<void> publish(
    DeviceScope scope,
    String revision,
    List<DeviceProfile> profiles,
  ) async {
    await _file(scope).update((old) {
      // Profiles are never deleted in v1. An empty first/final download cannot
      // erase a known nonempty registry (even after a generation change).
      if (old != null && (old['items'] as List).isNotEmpty && profiles.isEmpty) {
        c.fail();
      }
      if (old != null &&
          sameDeviceScope(old['scope'], scope.toJson()) &&
          BigInt.parse(old['directory_revision'] as String) >
              BigInt.parse(revision)) {
        c.fail();
      }
      return {
        'file_version': 1,
        'write_revision': '1',
        'scope': scope.toJson(),
        'directory_revision': revision,
        'items': profiles.map((p) => p.toJson()).toList(),
      };
    });
  }

  @override
  Future<List<DeviceProfile>?> read(DeviceScope accreditedScope) async {
    final j = await _file(accreditedScope).read();
    if (j == null || !sameDeviceScope(j['scope'], accreditedScope.toJson())) {
      return null;
    }
    return List.unmodifiable((j['items'] as List).map(DeviceProfile.fromJson));
  }
}
