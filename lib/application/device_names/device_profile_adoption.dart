import 'contracts/device_scope.dart';
import 'contracts/validation.dart' as c;

/// Private profile-only credential. Never serialized in a directory or snapshot.
class DeviceProfileAdoption {
  DeviceProfileAdoption.fromJson(Object? value) {
    final j = c.obj(value);
    requestId = c.uuid(j['request_id']);
    scope = DeviceScope.fromJson(j['scope']);
    deviceId = c.text(j['device_id']);
    secret = c.text(j['secret']);
    state = c.text(j['state']);
    endpoint = c.text(j['endpoint'], 2048);
    if (!RegExp(r'^[0-9a-f]{64}$').hasMatch(secret) ||
        ![
          'local',
          'pending',
          'approved',
          'revoked',
          'expired',
        ].contains(state)) {
      c.fail();
    }
    expiresAt = j['expires_at'] == null
        ? null
        : DateTime.parse(j['expires_at'] as String);
    if (state == 'approved' && expiresAt == null) c.fail();
  }
  late final String requestId, deviceId, secret, state, endpoint;
  late final DeviceScope scope;
  late final DateTime? expiresAt;
  Map<String, Object?> get request => {
    'contract_version': 1,
    'request_id': requestId,
    'scope': scope.toJson(),
    'device_id': deviceId,
  };
  Map<String, String> get headers => {
    'X-POS-Protocol': '2',
    'X-POS-Server': scope.serverInstanceId,
    'X-POS-Generation': scope.generationId,
    'X-POS-Device': deviceId,
    'Authorization': 'Bearer $secret',
  };
  Map<String, Object?> toJson() => {
    ...request,
    'secret': secret,
    'state': state,
    'endpoint': endpoint,
    'expires_at': expiresAt?.toUtc().toIso8601String(),
  };
  bool get approved =>
      state == 'approved' && expiresAt!.isAfter(DateTime.now());
}
