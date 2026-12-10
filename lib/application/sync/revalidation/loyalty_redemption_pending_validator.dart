import '../models/sync_event.dart';
import '../payloads/loyalty_points_redeemed_payload.dart';
import '../synced_event_history.dart';
import 'pending_conflict.dart';
import 'pending_event_validator.dart';

class LoyaltyRedemptionPendingValidator implements PendingEventValidator {
  LoyaltyRedemptionPendingValidator(this.history);
  final SyncedEventHistory history;
  @override
  Future<PendingConflict?> validate(
    SyncEvent event,
    Set<String> conflictedEventIds,
  ) async {
    for (final id in LoyaltyPointsRedeemedPayload.fromJson(
      event.payload,
    ).dependencies) {
      final dependency = await history.eventById(id);
      if (dependency == null ||
          conflictedEventIds.contains(id) ||
          [
            'conflict',
            'rejected',
            'not_required',
          ].contains(dependency.deliveryStatus)) {
        return const PendingConflict(
          'El canje no se pudo aplicar: sus antecedentes requieren revisión.',
        );
      }
    }
    return null;
  }

  // Status changes remove the debit from the derived balance automatically.
  @override
  Future<void> restore(SyncEvent event, PendingConflict conflict) async {}
}
