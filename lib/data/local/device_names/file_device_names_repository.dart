import 'dart:io';
import '../../../application/device_names/device_names_repository.dart';
import '../../../application/device_names/device_names_state.dart';
import 'durable_device_file.dart';

class FileDeviceNamesRepository implements DeviceNamesRepository {
  FileDeviceNamesRepository(
    Directory directory, {
    Future<void> Function(String)? afterBoundary,
  }) : storage = DurableDeviceFile(
         File('${directory.path}/device_names.v1.json'),
         validate: DeviceNamesState.fromJson,
         afterBoundary: afterBoundary,
       );
  final DurableDeviceFile storage;
  @override
  String? recoveryProblem;
  @override
  Future<DeviceNamesState?> read() async {
    final j = await storage.read();
    recoveryProblem = j == null && storage.hadCorruption
        ? 'local_alias_unrecoverable'
        : null;
    return j == null ? null : DeviceNamesState.fromJson(j);
  }

  @override
  Future<DeviceNamesState> update(
    DeviceNamesState Function(DeviceNamesState?) change,
  ) async => DeviceNamesState.fromJson(
    await storage.update(
      (j) => change(j == null ? null : DeviceNamesState.fromJson(j)).toJson(),
    ),
  );
}
