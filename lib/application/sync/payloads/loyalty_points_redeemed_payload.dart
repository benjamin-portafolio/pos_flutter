import '../../../domain/customer_cards/loyalty_calculator.dart';
import '../../../domain/customer_cards/loyalty_program.dart';
import '../local_event_store.dart';
import 'inventory_movement_payload.dart';
import 'loyalty_program_saved_payload.dart';

/// The event is the durable redemption ledger; no mutable balance is stored.
class LoyaltyPointsRedeemedPayload {
  LoyaltyPointsRedeemedPayload({
    required this.clienteId,
    required this.clienteEventId,
    required this.programEventId,
    required this.program,
    required this.occurredAtMs,
    required List<String> balanceEventIds,
  }) : balanceEventIds = List.unmodifiable(balanceEventIds) {
    for (final id in [
      clienteId,
      clienteEventId,
      programEventId,
      ...balanceEventIds,
    ]) {
      InventoryMovementPayload.requiredUuidV4(id, 'canje');
    }
    if (occurredAtMs <= 0 ||
        occurredAtMs > LoyaltyProgram.maxInteger ||
        balanceEventIds.toSet().length != balanceEventIds.length) {
      throw const FormatException('Fecha o antecedentes del canje inválidos.');
    }
  }
  static const aggregateType = 'customer_loyalty';
  static const eventType = 'loyalty_points_redeemed';
  static const capability = 'loyalty_redemptions_v1';
  final String clienteId, clienteEventId, programEventId;
  final LoyaltyProgram program;
  final int occurredAtMs;
  final List<String> balanceEventIds;
  BigInt get pointsAtoms =>
      BigInt.from(program.targetPoints) * LoyaltyCalculator.atomsPerPoint;
  Set<String> get dependencies => {
    clienteEventId,
    programEventId,
    ...balanceEventIds,
  };
  List<LocalEventRef> get refs => [
    LocalEventRef.affects(refType: aggregateType, refId: clienteId),
    LocalEventRef.uses(refType: 'cliente', refId: clienteId),
    LocalEventRef.uses(
      refType: LoyaltyProgramSavedPayload.aggregateType,
      refId: LoyaltyProgramSavedPayload.programId,
    ),
  ];
  Map<String, Object?> toJson() => {
    'cliente_id': clienteId,
    'cliente_event_id': clienteEventId,
    'program_event_id': programEventId,
    'program': program.toJson(),
    'occurred_at_ms': occurredAtMs,
    'balance_event_ids': balanceEventIds,
  };
  factory LoyaltyPointsRedeemedPayload.fromJson(Map<String, Object?> json) {
    if (json['cliente_id'] is! String ||
        json['cliente_event_id'] is! String ||
        json['program_event_id'] is! String ||
        json['program'] is! Map ||
        json['occurred_at_ms'] is! int ||
        json['balance_event_ids'] is! List ||
        (json['balance_event_ids'] as List).any((id) => id is! String)) {
      throw const FormatException('Canje inválido.');
    }
    return LoyaltyPointsRedeemedPayload(
      clienteId: json['cliente_id'] as String,
      clienteEventId: json['cliente_event_id'] as String,
      programEventId: json['program_event_id'] as String,
      program: LoyaltyProgram.fromJson(
        Map<String, Object?>.from(json['program'] as Map),
      ),
      occurredAtMs: json['occurred_at_ms'] as int,
      balanceEventIds: (json['balance_event_ids'] as List).cast<String>(),
    );
  }
}
