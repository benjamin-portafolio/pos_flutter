import '../../../domain/customer_cards/loyalty_program.dart';
import 'inventory_movement_payload.dart';

/// Frozen at checkout. Program/card conflicts block points, never move a sale
/// or its points silently to a different customer.
class LoyaltySaleSnapshot {
  LoyaltySaleSnapshot({
    required this.programEventId,
    required this.program,
    this.cardId,
    this.assignmentEventId,
  }) {
    InventoryMovementPayload.requiredUuidV4(programEventId, 'program_event_id');
    if ((cardId == null) != (assignmentEventId == null)) {
      throw const FormatException('Identidad de tarjeta incompleta.');
    }
    if (cardId != null) {
      InventoryMovementPayload.requiredUuidV4(cardId!, 'card_id');
      InventoryMovementPayload.requiredUuidV4(
        assignmentEventId!,
        'assignment_event_id',
      );
    }
  }
  final String programEventId;
  final LoyaltyProgram program;
  final String? cardId, assignmentEventId;
  Map<String, Object?> toJson() => {
    'schema_version': 1,
    'program_event_id': programEventId,
    'program': program.toJson(),
    if (cardId != null) 'card_id': cardId,
    if (assignmentEventId != null) 'assignment_event_id': assignmentEventId,
  };
  factory LoyaltySaleSnapshot.fromJson(Map<String, Object?> j) {
    if (j['schema_version'] != 1) {
      throw const FormatException('Contrato de puntos inválido.');
    }
    return LoyaltySaleSnapshot(
      programEventId: j['program_event_id'] as String,
      program: LoyaltyProgram.fromJson(
        Map<String, Object?>.from(j['program'] as Map),
      ),
      cardId: j['card_id'] as String?,
      assignmentEventId: j['assignment_event_id'] as String?,
    );
  }
}
