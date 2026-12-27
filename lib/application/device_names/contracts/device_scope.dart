import 'validation.dart';

class DeviceScope {
  const DeviceScope({
    required this.registryId,
    required this.serverInstanceId,
    required this.generationId,
  });
  final String registryId;
  final String serverInstanceId;
  final String generationId;
  factory DeviceScope.fromJson(Object? value) {
    final j = obj(value);
    keys(j, ["registry_id", "server_instance_id", "generation_id"], true);
    final result = DeviceScope(
      registryId: uuid(j['registry_id']),
      serverInstanceId: uuid(j['server_instance_id']),
      generationId: uuid(j['generation_id']),
    );
    return result;
  }
  Map<String, Object?> toJson() => {
    'registry_id': registryId,
    'server_instance_id': serverInstanceId,
    'generation_id': generationId,
  };
}
