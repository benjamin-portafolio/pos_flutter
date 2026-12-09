import 'inventory_movement_payload.dart';

class ClienteVentaBorradorSeleccionadoPayload {
  ClienteVentaBorradorSeleccionadoPayload({
    required this.clienteId,
    this.cardId,
    this.assignmentEventId,
  }) {
    if (clienteId != null) {
      InventoryMovementPayload.requiredUuidV4(clienteId!, 'cliente_id');
    }
    if ((cardId == null) != (assignmentEventId == null) ||
        (clienteId == null && cardId != null)) {
      throw const FormatException('Selección de cliente inválida.');
    }
    if (cardId != null) {
      InventoryMovementPayload.requiredUuidV4(cardId!, 'card_id');
      InventoryMovementPayload.requiredUuidV4(
        assignmentEventId!,
        'assignment_event_id',
      );
    }
  }
  static const aggregateType = 'sale_draft';
  static const eventType = 'cliente_venta_borrador_seleccionado';
  final String? clienteId, cardId, assignmentEventId;
  Map<String, Object?> toJson() => {
    'cliente_id': clienteId,
    'card_id': cardId,
    'assignment_event_id': assignmentEventId,
  };
  factory ClienteVentaBorradorSeleccionadoPayload.fromJson(
    Map<String, Object?> j,
  ) => ClienteVentaBorradorSeleccionadoPayload(
    clienteId: j['cliente_id'] as String?,
    cardId: j['card_id'] as String?,
    assignmentEventId: j['assignment_event_id'] as String?,
  );
}
