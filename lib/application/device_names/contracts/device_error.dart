import 'validation.dart';
import 'device_profile.dart';

class DeviceError {
  const DeviceError({
    required this.contractVersion,
    required this.code,
    required this.requestId,
    required this.currentProfile,
    required this.retryAfterSeconds,
  });
  final int contractVersion;
  final String code;
  final String? requestId;
  final DeviceProfile? currentProfile;
  final int? retryAfterSeconds;
  factory DeviceError.fromJson(Object? value) {
    final j = obj(value);
    keys(j, [
      'contract_version',
      'code',
      'request_id',
      'current_profile',
      'retry_after_seconds',
    ]);
    final retry = j['retry_after_seconds'];
    if (retry != null &&
        (retry is! num ||
            retry != retry.truncateToDouble() ||
            retry < 0 ||
            retry > 300)) {
      fail();
    }
    return DeviceError(
      contractVersion: version(j['contract_version']),
      code: text(j['code'], 80),
      requestId: j['request_id'] == null ? null : uuid(j['request_id']),
      currentProfile: j['current_profile'] == null
          ? null
          : DeviceProfile.fromJson(j['current_profile']),
      retryAfterSeconds: (retry as num?)?.toInt(),
    );
  }
  Map<String, Object?> toJson() => {
    'contract_version': contractVersion,
    'code': code,
    'request_id': requestId,
    'current_profile': currentProfile?.toJson(),
    'retry_after_seconds': retryAfterSeconds,
  };
}
