import 'contracts/device_profile.dart';
import 'device_names_state.dart';

/// Read model for S4; it does not resolve labels in business history.
class DeviceOwnName {
  const DeviceOwnName(
    this.state, {
    required this.serverSync,
    this.profileIsCurrent = true,
    this.effectiveDeviceId,
  });
  final DeviceNamesState state;
  final bool serverSync;
  final bool profileIsCurrent;
  final String? effectiveDeviceId;
  DeviceProfile? get confirmedProfile =>
      serverSync && profileIsCurrent ? state.profile : null;
  String get displayName =>
      state.localAlias ??
      confirmedProfile?.automaticName ??
      state.suggestedName;
  String get deviceId => serverSync
      ? (effectiveDeviceId ??
            state.ownership?['effective_device_id'] as String? ??
            state.localDeviceId)
      : state.localDeviceId;
  bool get pending =>
      serverSync && (state.isPending || confirmedProfile == null);
  String? get problem =>
      state.problem ?? state.toJson()['local_warning'] as String?;
}
