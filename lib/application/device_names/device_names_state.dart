import 'same_device_scope.dart';
import 'contracts/device_metadata.dart';
import 'contracts/device_profile.dart';
import 'contracts/device_scope.dart';
import 'contracts/validation.dart' as c;
import 'device_name_request.dart';

/// Versioned installation configuration; no commercial events or credentials.
class DeviceNamesState {
  DeviceNamesState.fromJson(Object? value)
    : _json = Map.unmodifiable(c.obj(value)) {
    if (_json['file_version'] != 1) c.fail();
    c.decimal(_json['write_revision']);
    c.text(_json['local_device_id']);
    DeviceMetadata.fromJson(_json['metadata']);
    c.alias(_json['local_alias']);
    c.decimal(_json['local_revision']);
    final owner = _json['ownership'];
    if (owner != null) {
      final o = c.obj(owner);
      c.text(o['effective_device_id']);
      final scope = DeviceScope.fromJson(o['scope']);
      if (o['confirmed_profile'] != null) {
        final p = DeviceProfile.fromJson(o['confirmed_profile']);
        if (p.deviceId != o['effective_device_id'] ||
            !sameDeviceScope(p.scope.toJson(), scope.toJson())) {
          c.fail();
        }
      }
    }
    final queue = _json['queue'];
    if (queue is! List || queue.length > 1) c.fail();
    for (final raw in queue) {
      final q = DeviceNameRequest.fromJson(raw);
      if (owner == null ||
          q.effectiveDeviceId != c.obj(owner)['effective_device_id'] ||
          !sameDeviceScope(q.scope.toJson(), c.obj(owner)['scope']) ||
          BigInt.parse(q.localRevision) > BigInt.parse(localRevision)) {
        c.fail();
      }
    }
    final intent = _json['unsent_intent'];
    if (intent != null) {
      final i = c.obj(intent);
      c.alias(i['custom_name']);
      if (c.decimal(i['local_revision']) != localRevision ||
          i['custom_name'] != localAlias) {
        c.fail();
      }
    }
    if (_json['rebase_count'] != null &&
        ![0, 1].contains(_json['rebase_count'])) {
      c.fail();
    }
    for (final q in (_json['quarantine'] as List? ?? [])) {
      DeviceNameRequest.fromJson(q);
    }
  }
  final Map<String, Object?> _json;
  factory DeviceNamesState.initial(String localId, DeviceMetadata metadata) =>
      DeviceNamesState.fromJson({
        'file_version': 1,
        'write_revision': '1',
        'local_device_id': localId,
        'metadata': metadata.toJson(),
        'local_alias': null,
        'local_revision': '1',
        'ownership': null,
        'queue': <Object?>[],
        'unsent_intent': null,
        'rebase_count': 0,
        'quarantine': <Object?>[],
      });
  Map<String, Object?> toJson() => {..._json};
  DeviceNamesState withValues(Map<String, Object?> values) =>
      DeviceNamesState.fromJson({..._json, ...values});
  String get localDeviceId => _json['local_device_id'] as String;
  String get localRevision => _json['local_revision'] as String;
  String get writeRevision => _json['write_revision'] as String;
  String? get localAlias => _json['local_alias'] as String?;
  DeviceMetadata get metadata => DeviceMetadata.fromJson(_json['metadata']);
  Map<String, Object?>? get ownership =>
      _json['ownership'] == null ? null : c.obj(_json['ownership']);
  DeviceProfile? get profile => ownership?['confirmed_profile'] == null
      ? null
      : DeviceProfile.fromJson(ownership!['confirmed_profile']);
  DeviceNameRequest? get request => (_json['queue'] as List).isEmpty
      ? null
      : DeviceNameRequest.fromJson((_json['queue'] as List).single);
  Map<String, Object?>? get intent =>
      _json['unsent_intent'] == null ? null : c.obj(_json['unsent_intent']);
  int get rebaseCount => _json['rebase_count'] as int? ?? 0;
  String? get problem => _json['problem'] as String?;
  String get suggestedName =>
      c.canonicalModel(metadata.toJson())['model_label'] as String;
  String get displayName =>
      localAlias ?? profile?.automaticName ?? suggestedName;
  bool get isPending => intent != null || request != null;
}

String nextDeviceRevision(String value) =>
    c.decimal((BigInt.parse(value) + BigInt.one).toString());
