import 'validation.dart';
import 'device_scope.dart';

class DeviceEdit {
  const DeviceEdit({
    required this.contractVersion,
    required this.requestId,
    required this.localRevision,
    required this.scope,
    required this.expectedProfileRevision,
    required this.customName,
  });
  final int contractVersion;
  final String requestId;
  final String localRevision;
  final DeviceScope scope;
  final String expectedProfileRevision;
  final String? customName;
  factory DeviceEdit.fromJson(Object? value) {
    final j = obj(value);
    keys(j, [
      "contract_version",
      "request_id",
      "local_revision",
      "scope",
      "expected_profile_revision",
      "custom_name",
    ], true);
    final result = DeviceEdit(
      contractVersion: version(j['contract_version']),
      requestId: uuid(j['request_id']),
      localRevision: decimal(j['local_revision']),
      scope: DeviceScope.fromJson(j['scope']),
      expectedProfileRevision: decimal(j['expected_profile_revision']),
      customName: alias(j['custom_name']),
    );
    return result;
  }
  Map<String, Object?> toJson() => {
    'contract_version': contractVersion,
    'request_id': requestId,
    'local_revision': localRevision,
    'scope': scope.toJson(),
    'expected_profile_revision': expectedProfileRevision,
    'custom_name': customName,
  };
}
