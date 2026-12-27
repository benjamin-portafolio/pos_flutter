import 'contracts/device_scope.dart';

bool sameDeviceScope(Object? left, Object? right) {
  if (left == null || right == null) return false;
  final a = DeviceScope.fromJson(left), b = DeviceScope.fromJson(right);
  return a.registryId == b.registryId &&
      a.serverInstanceId == b.serverInstanceId &&
      a.generationId == b.generationId;
}
