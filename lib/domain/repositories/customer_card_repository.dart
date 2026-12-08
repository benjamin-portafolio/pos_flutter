import '../customer_cards/customer_card_batch.dart';

abstract interface class CustomerCardRepository {
  Stream<List<CustomerCardBatch>> watchBatches();
  Future<CustomerCardBatch?> batch(String id);
}
