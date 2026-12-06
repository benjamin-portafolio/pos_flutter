import '../models/sync_event.dart';
import '../payloads/supplier_order_layout_saved_payload.dart';
import '../projections/supplier_order_layout_store.dart';
import '../synced_event_history.dart';
import 'pending_conflict.dart';
import 'pending_event_dependency_resolver.dart';
import 'pending_event_validator.dart';

class SupplierOrderLayoutPendingValidator implements PendingEventValidator {
  SupplierOrderLayoutPendingValidator(this.store, this.history);
  final SupplierOrderLayoutStore store;
  final SyncedEventHistory history;
  @override
  Future<PendingConflict?> validate(
    SyncEvent event,
    Set<String> conflictedEventIds,
  ) async {
    final p = SupplierOrderLayoutSavedPayload.fromJson(event.payload);
    final deps = PendingEventDependencyResolver(history);
    for (final id in {...p.dependencyEventIds, ?p.baseEventId}) {
      if (conflictedEventIds.contains(id) || await deps.hasFailed(id)) {
        return const PendingConflict(
          'El orden depende de un cambio en conflicto.',
        );
      }
    }
    final current = await store.find(p.supplierId);
    if (p.baseEventId == null && current?.createdEventId != event.eventId) {
      return const PendingConflict('Ya existe otro orden para el proveedor.');
    }
    if (p.baseEventId != null) {
      final base = await deps.resolveBase(
        baseEventId: p.baseEventId!,
        fallbackServerSequence: event.baseServerSequence,
      );
      if (!base.waitsForLocalDependency && base.serverSequence != null) {
        final official = await history.eventsForAggregateAfter(
          aggregateType: SupplierOrderLayoutSavedPayload.aggregateType,
          aggregateId: p.supplierId,
          serverSequence: base.serverSequence!,
        );
        if (official.any((e) => e.eventId != event.eventId)) {
          return const PendingConflict('El orden cambió en otro dispositivo.');
        }
      }
    }
    try {
      await store.catalogDependencies(p.supplierId, p.after, p.before);
    } catch (_) {
      return const PendingConflict('El catálogo del proveedor cambió.');
    }
    return null;
  }

  @override
  Future<void> restore(SyncEvent event, PendingConflict conflict) =>
      store.restore(event);
}
