import 'dart:io';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/device_names/contracts/device_metadata.dart';
import 'package:pos_flutter/application/device_names/contracts/device_profile.dart';
import 'package:pos_flutter/application/device_names/contracts/device_scope.dart';
import 'package:pos_flutter/application/device_names/contracts/validation.dart'
    as c;
import 'package:pos_flutter/application/device_names/device_information.dart';
import 'package:pos_flutter/application/device_names/device_names_service.dart';
import 'package:pos_flutter/application/device_names/device_names_response.dart';
import 'package:pos_flutter/application/device_names/device_names_target.dart';
import 'package:pos_flutter/application/device_names/device_names_transport.dart';
import 'package:pos_flutter/data/local/device_names/file_device_names_repository.dart';

const scope = DeviceScope(
  registryId: '11111111-1111-4111-8111-111111111111',
  serverInstanceId: '22222222-2222-4222-8222-222222222222',
  generationId: '33333333-3333-4333-8333-333333333333',
);
const localId = 'device_local';
const effectiveId = 'effective-binding';
final metadata = DeviceMetadata.fromJson({
  'platform': 'android',
  'manufacturer': 'Samsung',
  'model_code': 'SM-X110',
  'model_label': 'Galaxy Tab A9',
});
DeviceProfile profile({
  String id = effectiveId,
  String? alias,
  String revision = '1',
  String sequence = '1',
  DeviceScope? targetScope,
}) {
  final model = c.canonicalModel(metadata.toJson());
  final automatic = '${model['model_label']} #$sequence';
  return DeviceProfile.fromJson({
    'contract_version': 1,
    'scope': (targetScope ?? scope).toJson(),
    'device_id': id,
    'metadata': metadata.toJson(),
    ...model,
    'model_sequence': sequence,
    'automatic_name': automatic,
    'custom_name': alias,
    'display_name': alias ?? automatic,
    'profile_revision': revision,
  });
}

DeviceNamesResponse error(String code, {int status = 409, String? request}) =>
    DeviceNamesResponse(status, {
      'contract_version': 1,
      'code': code,
      'request_id': request,
      'current_profile': null,
      'retry_after_seconds': null,
    });
DeviceNamesResponse ack(Map<String, Object?> body, DeviceProfile p) =>
    DeviceNamesResponse(200, {
      'contract_version': 1,
      'request_id': body['request_id'],
      'local_revision': body['local_revision'],
      'profile': p.toJson(),
      'directory_revision': p.profileRevision,
    });
DeviceNamesResponse page(
  List<DeviceProfile> profiles, {
  String? cursor,
  String revision = '1',
}) => DeviceNamesResponse(200, {
  'contract_version': 1,
  'scope': scope.toJson(),
  'directory_revision': revision,
  'items': profiles.map((p) => p.toJson()).toList(),
  'next_cursor': cursor,
});
DeviceNamesTarget target({
  int epoch = 1,
  DeviceScope? targetScope,
  String deviceId = effectiveId,
  String endpoint = 'http://localhost:1234',
}) => DeviceNamesTarget(
  endpoint: endpoint,
  scope: targetScope ?? scope,
  deviceId: deviceId,
  transportEpoch: epoch,
  headers: {'Authorization': 'Bearer ${'a' * 64}'},
);

class Information implements DeviceInformation {
  int calls = 0;
  @override
  Future<DeviceMetadata> read() async {
    calls++;
    return metadata;
  }
}

DeviceNamesService service(
  Directory dir, {
  bool Function()? server,
  Information? information,
  Future<void> Function(String)? cut,
}) => DeviceNamesService(
  repository: FileDeviceNamesRepository(dir, afterBoundary: cut),
  information: information ?? Information(),
  localDeviceId: localId,
  isServerSync: server ?? () => true,
);

class Transport implements DeviceNamesTransport {
  Transport(this.handle);
  final Future<DeviceNamesResponse> Function(
    DeviceNamesTarget,
    String,
    String,
    Map<String, Object?>?,
  )
  handle;
  final calls = <Map<String, Object?>>[];
  @override
  Future<DeviceNamesResponse> send(
    DeviceNamesTarget t,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async {
    calls.add({'target': t, 'method': method, 'path': path, 'body': body});
    return handle(t, method, path, body);
  }

  @override
  void close() {}
}

AppConfig serverConfig() =>
    AppConfig.initial.copyWith(mode: AppMode.serverSync, setupCompleted: true);
