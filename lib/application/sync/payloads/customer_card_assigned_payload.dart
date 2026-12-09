import '../local_event_store.dart';
import 'inventory_movement_payload.dart';

class CustomerCardAssignedPayload {
  CustomerCardAssignedPayload({
    required this.cardId,
    required this.issuedEventId,
    required this.clienteId,
    required this.clienteEventId,
  }) {
    for (final id in [cardId, issuedEventId, clienteId, clienteEventId]) {
      InventoryMovementPayload.requiredUuidV4(id, 'asignación');
    }
  }
  static const aggregateType = 'customer_card_assignment';
  static const eventType = 'customer_card_assigned';
  static const capability = 'customer_loyalty_v1';
  final String cardId, issuedEventId, clienteId, clienteEventId;
  List<String> get dependencies => [issuedEventId, clienteEventId];
  List<LocalEventRef> get refs => [
    LocalEventRef.affects(refType: aggregateType, refId: cardId),
    LocalEventRef.uses(refType: 'customer_card', refId: cardId),
    LocalEventRef.uses(refType: 'cliente', refId: clienteId),
  ];
  Map<String, Object?> toJson() => {
    'card_id': cardId,
    'issued_event_id': issuedEventId,
    'cliente_id': clienteId,
    'cliente_event_id': clienteEventId,
  };
  factory CustomerCardAssignedPayload.fromJson(Map<String, Object?> j) =>
      CustomerCardAssignedPayload(
        cardId: j['card_id'] as String,
        issuedEventId: j['issued_event_id'] as String,
        clienteId: j['cliente_id'] as String,
        clienteEventId: j['cliente_event_id'] as String,
      );
}
