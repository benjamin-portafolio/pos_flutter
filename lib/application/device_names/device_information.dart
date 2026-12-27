import 'contracts/device_metadata.dart';

/// Minimum hardware description; never an installation identity.
abstract class DeviceInformation {
  Future<DeviceMetadata> read();
}
