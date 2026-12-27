import 'validation.dart';
import 'device_profile.dart';

class DeviceConfirmation {
  const DeviceConfirmation({
    required this.contractVersion,
    required this.requestId,
    required this.localRevision,
    required this.profile,
    required this.directoryRevision,
  });
  final int contractVersion;
  final String requestId;
  final String localRevision;
  final DeviceProfile profile;
  final String directoryRevision;
  factory DeviceConfirmation.fromJson(Object? value) {
    final j = obj(value);
    keys(j, [
      "contract_version",
      "request_id",
      "local_revision",
      "profile",
      "directory_revision",
    ], false);
    final result = DeviceConfirmation(
      contractVersion: version(j['contract_version']),
      requestId: uuid(j['request_id']),
      localRevision: decimal(j['local_revision']),
      profile: DeviceProfile.fromJson(j['profile']),
      directoryRevision: decimal(j['directory_revision']),
    );
    return result;
  }
  Map<String, Object?> toJson() => {
    'contract_version': contractVersion,
    'request_id': requestId,
    'local_revision': localRevision,
    'profile': profile.toJson(),
    'directory_revision': directoryRevision,
  };
}
