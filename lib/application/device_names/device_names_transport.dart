import 'device_names_target.dart';
import 'device_names_response.dart';

abstract class DeviceNamesTransport {
  Future<DeviceNamesResponse> send(
    DeviceNamesTarget target,
    String method,
    String path, {
    Map<String, Object?>? body,
  });
  void close();
}
