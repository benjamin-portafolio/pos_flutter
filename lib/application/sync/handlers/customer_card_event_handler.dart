import '../models/sync_event.dart';
import '../payloads/customer_card_batch_issued_payload.dart';
import '../payloads/loyalty_program_saved_payload.dart';
import '../projections/customer_card_store.dart';
import '../projections/loyalty_program_projection.dart';

class CustomerCardEventHandler {
  CustomerCardEventHandler(this.store);
  final CustomerCardStore store;
  Future<void> apply(SyncEvent e) => store.atomic(() async {
    if (e.eventType == CustomerCardBatchIssuedPayload.eventType) {
      final p = CustomerCardBatchIssuedPayload.fromJson(e.payload);
      if (e.aggregateType != CustomerCardBatchIssuedPayload.aggregateType ||
          e.aggregateId != p.intentId ||
          e.baseVersion != 1 ||
          e.baseServerSequence != null) {
        throw const FormatException('Sobre de emisión inválido.');
      }
      final current = await store.batch(p.intentId);
      if (current?.eventId == e.eventId) return;
      if (current != null &&
          !['conflict', 'rejected'].contains(current.deliveryStatus)) {
        throw StateError('La intención ya fue emitida.');
      }
      await store.insertBatch(e, p);
    } else if (e.eventType == LoyaltyProgramSavedPayload.eventType) {
      final p = LoyaltyProgramSavedPayload.fromJson(e.payload);
      if (e.aggregateType != LoyaltyProgramSavedPayload.aggregateType ||
          e.aggregateId != LoyaltyProgramSavedPayload.programId ||
          e.baseVersion == null ||
          e.baseVersion! < 1) {
        throw const FormatException('Sobre de programa inválido.');
      }
      final current = await store.program();
      if (current?.lastEventId == e.eventId) return;
      if (p.baseEventId == null
          ? current != null ||
                e.baseVersion != 1 ||
                e.baseServerSequence != null
          : current == null ||
                current.lastEventId != p.baseEventId ||
                current.version != e.baseVersion ||
                (e.baseServerSequence != null &&
                    current.lastServerSequence != e.baseServerSequence) ||
                !LoyaltyProgramSavedPayload.same(current.program, p.before)) {
        throw StateError('El programa cambió. Vuelve a abrirlo.');
      }
      await store.saveProgram(
        LoyaltyProgramProjection(
          id: e.aggregateId,
          program: p.after,
          version: current == null ? 1 : current.version + 1,
          createdEventId: current?.createdEventId ?? e.eventId,
          lastEventId: e.eventId,
          lastServerSequence: e.serverSequence ?? current?.lastServerSequence,
        ),
      );
    } else {
      throw const FormatException('Evento de tarjetas no soportado.');
    }
  });
}
