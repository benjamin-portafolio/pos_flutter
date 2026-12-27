import 'dart:io';
import '../../../application/device_names/device_adoption_repository.dart';
import '../../../application/device_names/device_profile_adoption.dart';
import 'durable_device_file.dart';

class FileDeviceAdoptionRepository implements DeviceAdoptionRepository {
  FileDeviceAdoptionRepository(Directory directory)
    : _file = DurableDeviceFile(
        File('${directory.path}/device_profile_adoption.v1.json'),
        validate: (j) {
          DeviceProfileAdoption.fromJson(j['adoption']);
        },
      );
  final DurableDeviceFile _file;
  @override
  Future<DeviceProfileAdoption?> read() async {
    final j = await _file.read();
    return j == null ? null : DeviceProfileAdoption.fromJson(j['adoption']);
  }

  @override
  Future<void> write(DeviceProfileAdoption adoption) async {
    await _file.update(
      (_) => {'write_revision': '1', 'adoption': adoption.toJson()},
    );
  }
}
