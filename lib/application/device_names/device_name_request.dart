import 'same_device_scope.dart';
import 'contracts/device_edit.dart';
import 'contracts/device_register.dart';
import 'contracts/device_scope.dart';
import 'contracts/validation.dart' as c;

class DeviceNameRequest {
  DeviceNameRequest.fromJson(Object? value) {
    final j = c.obj(value);
    operation = c.text(j['operation']);
    final raw = c.obj(j['body']);
    body = Map.unmodifiable(switch (operation) {
      'register' => DeviceRegister.fromJson(raw).toJson(),
      'edit' => DeviceEdit.fromJson(raw).toJson(),
      _ => c.fail(),
    });
    requestId = c.text(j['request_id']);
    localRevision = c.decimal(j['local_revision']);
    scope = DeviceScope.fromJson(j['scope']);
    effectiveDeviceId = c.text(j['effective_device_id']);
    state = c.text(j['state']);
    if (!['queued', 'sent'].contains(state) ||
        requestId != body['request_id'] ||
        localRevision != body['local_revision'] ||
        !sameDeviceScope(scope.toJson(), body['scope'])) {
      c.fail();
    }
  }
  late final String operation,
      requestId,
      localRevision,
      effectiveDeviceId,
      state;
  late final DeviceScope scope;
  late final Map<String, Object?> body;
  Map<String, Object?> toJson() => {
    'operation': operation,
    'request_id': requestId,
    'local_revision': localRevision,
    'scope': scope.toJson(),
    'effective_device_id': effectiveDeviceId,
    'body': body,
    'state': state,
  };
  DeviceNameRequest get sent =>
      DeviceNameRequest.fromJson({...toJson(), 'state': 'sent'});
}
