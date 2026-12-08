import '../models/sync_event.dart';
import '../payloads/loyalty_program_saved_payload.dart';
import '../projections/customer_card_store.dart';
import '../synced_event_history.dart';
import 'pending_event_validator.dart';
import 'pending_event_dependency_resolver.dart';
import 'pending_conflict.dart';

class LoyaltyProgramPendingValidator implements PendingEventValidator {
  LoyaltyProgramPendingValidator(this.store, this.history);
  final CustomerCardStore store;
  final SyncedEventHistory history;
  @override
  Future<PendingConflict?> validate(
    SyncEvent e,
    Set<String> conflictedEventIds,
  ) async {
    final p = LoyaltyProgramSavedPayload.fromJson(e.payload);
    if (p.baseEventId == null) {
      if ((await store.program())?.createdEventId != e.eventId) {
        return const PendingConflict('Ya existe otro programa oficial.');
      }
    } else {
      final deps = PendingEventDependencyResolver(history);
      if (conflictedEventIds.contains(p.baseEventId) ||
          await deps.hasFailed(p.baseEventId!)) {
        return const PendingConflict('La base del programa está en conflicto.');
      }
      final base = await deps.resolveBase(
        baseEventId: p.baseEventId!,
        fallbackServerSequence: e.baseServerSequence,
      );
      if (!base.waitsForLocalDependency &&
          base.serverSequence != null &&
          (await history.eventsForAggregateAfter(
            aggregateType: e.aggregateType,
            aggregateId: e.aggregateId,
            serverSequence: base.serverSequence!,
          )).any((v) => v.eventId != e.eventId)) {
        return const PendingConflict('El programa cambió oficialmente.');
      }
    }
    return null;
  }

  @override
  Future<void> restore(SyncEvent e, PendingConflict conflict) =>
      store.restore(e);
}
