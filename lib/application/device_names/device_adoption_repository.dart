import 'device_profile_adoption.dart';

abstract class DeviceAdoptionRepository {
  Future<DeviceProfileAdoption?> read();
  Future<void> write(DeviceProfileAdoption adoption);
}
