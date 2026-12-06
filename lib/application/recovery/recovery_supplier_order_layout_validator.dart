import 'dart:convert';
import 'recovery_snapshot.dart';
import '../sync/payloads/supplier_order_layout_saved_payload.dart';

/// Contrasta ambas direcciones historia/proyección sin ejecutar handlers.
class RecoverySupplierOrderLayoutValidator {
  static void validate(RecoverySnapshot snapshot) {
    void check(bool ok) {
      if (!ok) {
        throw StateError(
          'Historia/proyección del orden de pedidos incoherente.',
        );
      }
    }

    final hasTables = snapshot.tables.contains('supplier_order_layouts');
    final projected = <String>{};
    if (hasTables) {
      for (final row in snapshot.rows('supplier_order_layouts')) {
        final id = row['id'] as String;
        projected.add(id);
        final chain = <Map<String, Object?>>[];
        final seen = <String>{};
        var cursor = row['last_event_id'] as String?;
        while (cursor != null) {
          check(seen.add(cursor));
          final e = snapshot.event(cursor);
          check(
            e != null &&
                e['aggregate_type'] ==
                    SupplierOrderLayoutSavedPayload.aggregateType &&
                e['aggregate_id'] == id &&
                e['event_type'] == SupplierOrderLayoutSavedPayload.eventType,
          );
          chain.add(e!);
          cursor = SupplierOrderLayoutSavedPayload.fromJson(
            Map<String, Object?>.from(
              jsonDecode(e['payload'] as String) as Map,
            ),
          ).baseEventId;
        }
        var ids = <String>[];
        var version = 0;
        Map<String, Object?>? last;
        for (final e in chain.reversed) {
          final p = SupplierOrderLayoutSavedPayload.fromJson(
            Map<String, Object?>.from(
              jsonDecode(e['payload'] as String) as Map,
            ),
          );
          check(
            p.supplierId == id &&
                p.baseEventId == last?['event_id'] &&
                e['base_version'] == (version == 0 ? 1 : version) &&
                SupplierOrderLayoutSavedPayload.same(ids, p.before),
          );
          for (final dep in p.dependencyEventIds) {
            check(snapshot.event(dep) != null);
          }
          ids = p.after;
          version++;
          last = e;
        }
        check(
          last != null &&
              row['supplier_id'] == id &&
              row['active'] == 1 &&
              row['version'] == version &&
              row['created_event_id'] == chain.last['event_id'] &&
              row['last_server_sequence'] == last['server_sequence'],
        );
        final items =
            snapshot
                .relatedRows('supplier_order_layout_items', 'layout_id', id)
                .toList()
              ..sort(
                (a, b) =>
                    (a['position'] as int).compareTo(b['position'] as int),
              );
        check(items.length == ids.length);
        for (var i = 0; i < ids.length; i++) {
          check(items[i]['variant_id'] == ids[i] && items[i]['position'] == i);
        }
      }
    }
    for (final e in snapshot.rows('events')) {
      if (e['event_type'] == SupplierOrderLayoutSavedPayload.eventType &&
          e['delivery_status'] == 'delivered') {
        check(projected.contains(e['aggregate_id']));
      }
    }
  }
}
