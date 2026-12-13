import '../../../domain/customer_cards/customer_card_batch.dart';
import '../../../domain/customer_cards/assigned_customer_card.dart';
import '../models/sync_event.dart';
import '../payloads/customer_card_batch_issued_payload.dart';
import 'loyalty_program_projection.dart';

abstract interface class CustomerCardStore {
  Future<T> atomic<T>(Future<T> Function() action);
  Future<LoyaltyProgramProjection?> program();
  Future<void> saveProgram(LoyaltyProgramProjection p);
  Future<CustomerCardBatch?> batch(String id);
  Stream<List<CustomerCardBatch>> watchBatches();
  Stream<List<AssignedCustomerCard>> watchAssignedCards(String clienteId);
  Future<void> insertBatch(SyncEvent e, CustomerCardBatchIssuedPayload p);
  Future<void> acknowledge(SyncEvent e, int sequence);
  Future<void> restore(SyncEvent e);
}
