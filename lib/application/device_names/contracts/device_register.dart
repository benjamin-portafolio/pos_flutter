import 'validation.dart';
import 'device_scope.dart';
import 'device_metadata.dart';

class DeviceRegister {
  const DeviceRegister({
    required this.contractVersion,
    required this.requestId,
    required this.localRevision,
    required this.scope,
    required this.metadata,
  });
  final int contractVersion;
  final String requestId;
  final String localRevision;
  final DeviceScope scope;
  final DeviceMetadata metadata;
  factory DeviceRegister.fromJson(Object? value) {
    final j = obj(value);
    keys(j, [
      "contract_version",
      "request_id",
      "local_revision",
      "scope",
      "metadata",
    ], true);
    final result = DeviceRegister(
      contractVersion: version(j['contract_version']),
      requestId: uuid(j['request_id']),
      localRevision: decimal(j['local_revision']),
      scope: DeviceScope.fromJson(j['scope']),
      metadata: DeviceMetadata.fromJson(j['metadata']),
    );
    return result;
  }
  Map<String, Object?> toJson() => {
    'contract_version': contractVersion,
    'request_id': requestId,
    'local_revision': localRevision,
    'scope': scope.toJson(),
    'metadata': metadata.toJson(),
  };
}
