import 'contracts/device_scope.dart';

/// Captured authorization and destination of one operation. Do not log headers.
class DeviceNamesTarget {
  DeviceNamesTarget({
    required this.endpoint,
    required this.scope,
    required this.deviceId,
    required this.transportEpoch,
    required Map<String, String> headers,
  }) : headers = Map.unmodifiable(headers);
  final String endpoint, deviceId;
  final DeviceScope scope;
  final int transportEpoch;
  final Map<String, String> headers;
}
