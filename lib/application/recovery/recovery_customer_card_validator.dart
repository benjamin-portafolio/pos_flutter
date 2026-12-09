import 'recovery_customer_loyalty_validator.dart';
import 'dart:convert';
import 'recovery_snapshot.dart';
import '../../domain/customer_cards/loyalty_program.dart';
import '../sync/payloads/customer_card_batch_issued_payload.dart';
import '../sync/payloads/loyalty_program_saved_payload.dart';

class RecoveryCustomerCardValidator {
  static void validate(RecoverySnapshot s) {
    RecoveryCustomerLoyaltyValidator.validate(s);
    void check(bool b) {
      if (!b) {
        throw StateError(
          'Historia/proyección de tarjetas o programa incoherente.',
        );
      }
    }

    if (!s.tables.contains('customer_card_batches')) return;
    final projected = <String>{};
    for (final b in s.rows('customer_card_batches')) {
      projected.add(b['id'] as String);
      final e = s.event(b['created_event_id'] as String);
      check(e != null);
      final p = CustomerCardBatchIssuedPayload.fromJson(
        Map<String, Object?>.from(jsonDecode(e!['payload'] as String) as Map),
      );
      check(
        e['event_type'] == CustomerCardBatchIssuedPayload.eventType &&
            e['aggregate_type'] ==
                CustomerCardBatchIssuedPayload.aggregateType &&
            e['aggregate_id'] == b['id'] &&
            e['base_version'] == 1 &&
            e['base_server_sequence'] == null &&
            p.intentId == b['id'] &&
            b['intent_id'] == b['id'] &&
            b['card_count'] == p.cards.length &&
            b['occurred_at_ms'] == p.occurredAtMs &&
            b['device_id'] == e['device_id'] &&
            b['snapshot_json'] == jsonEncode(p.snapshot.toJson()) &&
            b['last_event_id'] == e['event_id'] &&
            b['version'] == 1 &&
            b['active'] == 1 &&
            b['last_server_sequence'] == e['server_sequence'],
      );
      final cards =
          s
              .relatedRows('customer_cards', 'batch_id', b['id'] as String)
              .toList()
            ..sort(
              (a, b) => (a['position'] as int).compareTo(b['position'] as int),
            );
      check(cards.length == p.cards.length);
      for (var i = 0; i < cards.length; i++) {
        final c = cards[i];
        check(
          c['id'] == p.cards[i].id &&
              c['code'] == p.cards[i].code &&
              c['position'] == i &&
              c['version'] == 1 &&
              c['active'] == 1 &&
              c['created_event_id'] == e['event_id'] &&
              c['last_event_id'] == e['event_id'] &&
              c['last_server_sequence'] == e['server_sequence'],
        );
      }
    }
    for (final e in s.rows('events')) {
      if (e['event_type'] == CustomerCardBatchIssuedPayload.eventType &&
          e['delivery_status'] == 'delivered') {
        check(projected.contains(e['aggregate_id']));
      }
    }
    for (final b in s.rows('loyalty_programs')) {
      final chain = <Map<String, Object?>>[], seen = <String>{};
      String? cursor = b['last_event_id'] as String?;
      while (cursor != null) {
        check(seen.add(cursor));
        final e = s.event(cursor);
        check(e != null);
        chain.add(e!);
        cursor = LoyaltyProgramSavedPayload.fromJson(
          Map<String, Object?>.from(jsonDecode(e['payload'] as String) as Map),
        ).baseEventId;
      }
      LoyaltyProgram? program;
      String? last, creator;
      var version = 0;
      for (final e in chain.reversed) {
        final p = LoyaltyProgramSavedPayload.fromJson(
          Map<String, Object?>.from(jsonDecode(e['payload'] as String) as Map),
        );
        check(
          e['aggregate_type'] == LoyaltyProgramSavedPayload.aggregateType &&
              e['aggregate_id'] == LoyaltyProgramSavedPayload.programId &&
              e['event_type'] == LoyaltyProgramSavedPayload.eventType &&
              e['base_version'] == (version == 0 ? 1 : version) &&
              p.baseEventId == last &&
              LoyaltyProgramSavedPayload.same(program, p.before),
        );
        creator ??= e['event_id'] as String;
        last = e['event_id'] as String;
        program = p.after;
        version++;
      }
      check(
        last != null &&
            b['id'] == LoyaltyProgramSavedPayload.programId &&
            b['version'] == version &&
            b['active'] == 1 &&
            b['created_event_id'] == creator &&
            b['last_server_sequence'] == chain.first['server_sequence'] &&
            LoyaltyProgramSavedPayload.same(
              program,
              b['program_json'] == null
                  ? null
                  : LoyaltyProgram.fromJson(
                      Map<String, Object?>.from(
                        jsonDecode(b['program_json'] as String) as Map,
                      ),
                    ),
            ),
      );
    }
  }
}
