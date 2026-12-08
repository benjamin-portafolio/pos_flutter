import 'dart:convert';
import '../../../domain/customer_cards/loyalty_program.dart';
import 'supplier_json.dart';

class LoyaltyProgramSavedPayload {
  LoyaltyProgramSavedPayload({
    required String? baseEventId,
    required this.before,
    required this.after,
  }) : baseEventId = baseEventId == null
           ? null
           : SupplierJson.uuid(baseEventId, 'base_event_id') {
    if (this.baseEventId == null && before != null) {
      throw const FormatException('Programa nuevo con estado anterior.');
    }
  }
  static const aggregateType = 'loyalty_program',
      eventType = 'loyalty_program_saved',
      capability = 'customer_cards_v1';
  static const programId = '00000000-0000-4000-8000-000000000001';
  final String? baseEventId;
  final LoyaltyProgram? before, after;
  static LoyaltyProgram? _parse(Object? v) => v == null
      ? null
      : LoyaltyProgram.fromJson(Map<String, Object?>.from(v as Map));
  factory LoyaltyProgramSavedPayload.fromJson(Map<String, Object?> j) =>
      LoyaltyProgramSavedPayload(
        baseEventId: j['base_event_id'] == null
            ? null
            : SupplierJson.uuid(j['base_event_id'], 'base_event_id'),
        before: _parse(j['before']),
        after: _parse(j['after']),
      );
  Map<String, Object?> toJson() => {
    'base_event_id': baseEventId,
    'before': before?.toJson(),
    'after': after?.toJson(),
  };
  static bool same(LoyaltyProgram? a, LoyaltyProgram? b) =>
      jsonEncode(a?.toJson()) == jsonEncode(b?.toJson());
}
