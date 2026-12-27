import 'contracts/device_profile.dart';
import 'contracts/device_scope.dart';

abstract class DeviceDirectoryRepository {
  Future<void> publish(
    DeviceScope scope,
    String revision,
    List<DeviceProfile> profiles,
  );
  Future<List<DeviceProfile>?> read(DeviceScope accreditedScope);
}
