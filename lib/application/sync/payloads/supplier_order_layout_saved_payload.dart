import 'supplier_json.dart';

/// Snapshot completo del orden; la base anterior permite revertir la proyección optimista.
class SupplierOrderLayoutSavedPayload {
  SupplierOrderLayoutSavedPayload({
    required String supplierId,
    required String? baseEventId,
    required List<String> before,
    required List<String> after,
    required List<String> dependencyEventIds,
  }) : supplierId = SupplierJson.uuid(supplierId, 'supplier_id'),
       baseEventId = baseEventId == null
           ? null
           : SupplierJson.uuid(baseEventId, 'base_event_id'),
       before = _ids(before, 'before'),
       after = _ids(after, 'after'),
       dependencyEventIds = _ids(dependencyEventIds, 'dependency_event_ids') {
    if (this.baseEventId == null && this.before.isNotEmpty) {
      throw const FormatException('Un orden nuevo no tiene estado anterior.');
    }
  }
  static const aggregateType = 'supplier_order_layout';
  static const eventType = 'supplier_order_layout_saved';
  static const capability = 'supplier_order_layouts_v1';
  final String supplierId;
  final String? baseEventId;
  final List<String> before, after, dependencyEventIds;
  static List<String> _ids(Object? value, String field) {
    if (value is! List) throw FormatException('$field debe ser una lista.');
    final ids = value.map((v) => SupplierJson.uuid(v, field)).toList();
    if (ids.toSet().length != ids.length) {
      throw FormatException('$field contiene duplicados.');
    }
    return List.unmodifiable(ids);
  }

  factory SupplierOrderLayoutSavedPayload.fromJson(Map<String, Object?> json) =>
      SupplierOrderLayoutSavedPayload(
        supplierId: SupplierJson.uuid(json['supplier_id'], 'supplier_id'),
        baseEventId: json['base_event_id'] == null
            ? null
            : SupplierJson.uuid(json['base_event_id'], 'base_event_id'),
        before: _ids(json['before'], 'before'),
        after: _ids(json['after'], 'after'),
        dependencyEventIds: _ids(
          json['dependency_event_ids'],
          'dependency_event_ids',
        ),
      );
  Map<String, Object?> toJson() => {
    'supplier_id': supplierId,
    'base_event_id': baseEventId,
    'before': before,
    'after': after,
    'dependency_event_ids': dependencyEventIds,
  };
  static bool same(List<String> a, List<String> b) =>
      a.length == b.length &&
      List.generate(a.length, (i) => a[i] == b[i]).every((v) => v);
}
