import '../../domain/customer_cards/customer_card_batch.dart';
import 'customer_card_document.dart';

abstract interface class CustomerCardDocuments {
  Future<CustomerCardDocument?> open(String batchId);
  Future<CustomerCardDocument> publish(
    CustomerCardBatch batch, {
    required bool recovery,
  });
}
