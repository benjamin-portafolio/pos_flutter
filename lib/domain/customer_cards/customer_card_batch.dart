import 'customer_card.dart';
import 'customer_card_snapshot.dart';

class CustomerCardBatch {
  const CustomerCardBatch({
    required this.id,
    required this.snapshot,
    required this.cards,
    required this.deviceId,
    required this.occurredAtMs,
    required this.eventId,
    required this.deliveryStatus,
  });
  final String id, deviceId, eventId, deliveryStatus;
  final int occurredAtMs;
  final CustomerCardSnapshot snapshot;
  final List<CustomerCard> cards;
}
