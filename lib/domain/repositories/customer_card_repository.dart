import '../customer_cards/customer_card_batch.dart';
import '../customer_cards/assigned_customer_card.dart';

abstract interface class CustomerCardRepository {
  Stream<List<CustomerCardBatch>> watchBatches();
  Future<CustomerCardBatch?> batch(String id);
  Stream<List<AssignedCustomerCard>> watchAssignedCards(String clienteId);
}
