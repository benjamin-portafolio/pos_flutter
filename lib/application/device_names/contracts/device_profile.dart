import 'validation.dart';
import 'device_scope.dart';
import 'device_metadata.dart';

class DeviceProfile {
  const DeviceProfile({
    required this.contractVersion,
    required this.scope,
    required this.deviceId,
    required this.metadata,
    required this.modelKeyVersion,
    required this.modelKey,
    required this.modelLabel,
    required this.modelSequence,
    required this.automaticName,
    required this.customName,
    required this.displayName,
    required this.profileRevision,
  });
  final int contractVersion;
  final DeviceScope scope;
  final String deviceId;
  final DeviceMetadata metadata;
  final int modelKeyVersion;
  final String modelKey;
  final String modelLabel;
  final String modelSequence;
  final String automaticName;
  final String? customName;
  final String displayName;
  final String profileRevision;
  factory DeviceProfile.fromJson(Object? value) {
    final j = obj(value);
    keys(j, [
      "contract_version",
      "scope",
      "device_id",
      "metadata",
      "model_key_version",
      "model_key",
      "model_label",
      "model_sequence",
      "automatic_name",
      "custom_name",
      "display_name",
      "profile_revision",
    ], false);
    final result = DeviceProfile(
      contractVersion: version(j['contract_version']),
      scope: DeviceScope.fromJson(j['scope']),
      deviceId: text(j['device_id']),
      metadata: DeviceMetadata.fromJson(j['metadata']),
      modelKeyVersion: version(j['model_key_version']),
      modelKey: text(j['model_key'], 2048),
      modelLabel: text(j['model_label'], 201),
      modelSequence: decimal(j['model_sequence']),
      automaticName: text(j['automatic_name'], 222),
      customName: alias(j['custom_name']),
      displayName: text(j['display_name'], 222),
      profileRevision: decimal(j['profile_revision']),
    );
    final model = canonicalModel(result.metadata.toJson());
    if (result.modelKey != model['model_key'] ||
        result.modelLabel != model['model_label'] ||
        result.automaticName !=
            '${result.modelLabel} #${result.modelSequence}' ||
        result.displayName != (result.customName ?? result.automaticName)) {
      fail();
    }
    return result;
  }
  Map<String, Object?> toJson() => {
    'contract_version': contractVersion,
    'scope': scope.toJson(),
    'device_id': deviceId,
    'metadata': metadata.toJson(),
    'model_key_version': modelKeyVersion,
    'model_key': modelKey,
    'model_label': modelLabel,
    'model_sequence': modelSequence,
    'automatic_name': automaticName,
    'custom_name': customName,
    'display_name': displayName,
    'profile_revision': profileRevision,
  };
}
