import '../../application/sync/projections/customer_card_store.dart';
import '../../domain/repositories/customer_card_repository.dart';
import '../../domain/customer_cards/customer_card_batch.dart';
import '../../domain/customer_cards/assigned_customer_card.dart';

class DriftCustomerCardRepository implements CustomerCardRepository {
  const DriftCustomerCardRepository(this.store);
  final CustomerCardStore store;
  @override
  Stream<List<CustomerCardBatch>> watchBatches() => store.watchBatches();
  @override
  Future<CustomerCardBatch?> batch(String id) => store.batch(id);
  @override
  Stream<List<AssignedCustomerCard>> watchAssignedCards(String clienteId) =>
      store.watchAssignedCards(clienteId);
}
