import 'validation.dart';
import 'device_scope.dart';
import 'device_profile.dart';

class DeviceDirectory {
  const DeviceDirectory({
    required this.contractVersion,
    required this.scope,
    required this.directoryRevision,
    required this.items,
    required this.nextCursor,
  });
  final int contractVersion;
  final DeviceScope scope;
  final String directoryRevision;
  final List<DeviceProfile> items;
  final String? nextCursor;
  factory DeviceDirectory.fromJson(Object? value) {
    final j = obj(value);
    keys(j, [
      "contract_version",
      "scope",
      "directory_revision",
      "items",
      "next_cursor",
    ], false);
    final result = DeviceDirectory(
      contractVersion: version(j['contract_version']),
      scope: DeviceScope.fromJson(j['scope']),
      directoryRevision: decimal(j['directory_revision'], true),
      items: (j['items'] is List
          ? (j['items'] as List).map(DeviceProfile.fromJson).toList()
          : fail()),
      nextCursor: cursor(j['next_cursor']),
    );
    if (result.items.length > 100 ||
        result.items.map((p) => p.deviceId).toSet().length !=
            result.items.length ||
        result.items.any(
          (p) => !same(p.scope.toJson(), result.scope.toJson()),
        ) ||
        (result.nextCursor != null && result.items.isEmpty)) {
      fail();
    }
    return result;
  }
  Map<String, Object?> toJson() => {
    'contract_version': contractVersion,
    'scope': scope.toJson(),
    'directory_revision': directoryRevision,
    'items': items.map((p) => p.toJson()).toList(),
    'next_cursor': nextCursor,
  };
}
