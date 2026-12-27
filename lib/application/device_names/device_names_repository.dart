import 'device_names_state.dart';

/// Serial durable transactions. A successful update is already on disk.
abstract class DeviceNamesRepository {
  String? get recoveryProblem;
  Future<DeviceNamesState?> read();
  Future<DeviceNamesState> update(
    DeviceNamesState Function(DeviceNamesState?) change,
  );
}
