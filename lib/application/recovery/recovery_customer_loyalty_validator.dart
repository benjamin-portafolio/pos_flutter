import 'dart:convert';
import 'recovery_snapshot.dart';
import '../sync/payloads/customer_card_assigned_payload.dart';
import '../sync/payloads/loyalty_points_redeemed_payload.dart';
import '../sync/payloads/venta_confirmada_payload.dart';
import '../sync/payloads/loyalty_program_saved_payload.dart';
import '../sync/payloads/sale_adjustment_payload.dart';
import '../../domain/customer_cards/loyalty_calculator.dart';
import '../../domain/customer_cards/loyalty_ledger.dart';
import '../../domain/creditos/account_entry.dart';
import '../../domain/creditos/customer_account.dart';

class RecoveryCustomerLoyaltyValidator {
  static void validate(RecoverySnapshot s) {
    if (!s.tables.contains('customer_card_assignments')) return;
    void check(bool valid) {
      if (!valid) {
        throw StateError(
          'Asignaciones o puntos no corresponden a su historia.',
        );
      }
    }

    Map<String, Object?> payload(Map<String, Object?> e) =>
        Map<String, Object?>.from(jsonDecode(e['payload'] as String) as Map);
    for (final e
        in s
            .rows('events')
            .where(
              (e) => e['event_type'] == LoyaltyPointsRedeemedPayload.eventType,
            )) {
      final p = LoyaltyPointsRedeemedPayload.fromJson(payload(e));
      check(
        e['aggregate_type'] == LoyaltyPointsRedeemedPayload.aggregateType &&
            e['aggregate_id'] == p.clienteId &&
            e['base_version'] == 1 &&
            e['base_server_sequence'] == null &&
            !p.dependencies.contains(e['event_id']),
      );
      if (['conflict', 'rejected'].contains(e['delivery_status'])) continue;
      final program = s.event(p.programEventId);
      check(
        program != null &&
            program['event_type'] == LoyaltyProgramSavedPayload.eventType &&
            LoyaltyProgramSavedPayload.same(
              LoyaltyProgramSavedPayload.fromJson(payload(program)).after,
              p.program,
            ) &&
            s
                .rows('clientes')
                .any(
                  (c) =>
                      c['id'] == p.clienteId &&
                      c['created_event_id'] == p.clienteEventId,
                ),
      );
      for (final id in p.dependencies) {
        check(s.event(id) != null);
      }
    }
    final assignments = {
      for (final a in s.rows('customer_card_assignments'))
        a['card_id'] as String: a,
    };
    final seenAssignments = <String>{};
    for (final a in assignments.values) {
      final e = s.event(a['created_event_id'] as String);
      check(e != null);
      final p = CustomerCardAssignedPayload.fromJson(payload(e!));
      check(
        e['event_type'] == CustomerCardAssignedPayload.eventType &&
            e['aggregate_type'] == CustomerCardAssignedPayload.aggregateType &&
            e['aggregate_id'] == p.cardId &&
            e['base_version'] == 1 &&
            e['base_server_sequence'] == null &&
            a['id'] == p.cardId &&
            a['card_id'] == p.cardId &&
            a['cliente_id'] == p.clienteId &&
            a['version'] == 1 &&
            a['active'] == 1 &&
            a['last_event_id'] == e['event_id'] &&
            a['last_server_sequence'] == e['server_sequence'] &&
            s
                .rows('customer_cards')
                .any(
                  (c) =>
                      c['id'] == p.cardId &&
                      c['created_event_id'] == p.issuedEventId,
                ) &&
            s
                .rows('clientes')
                .any(
                  (c) =>
                      c['id'] == p.clienteId &&
                      c['created_event_id'] == p.clienteEventId,
                ),
      );
      seenAssignments.add(e['event_id'] as String);
    }
    for (final e
        in s
            .rows('events')
            .where(
              (e) =>
                  e['event_type'] == CustomerCardAssignedPayload.eventType &&
                  !['conflict', 'rejected'].contains(e['delivery_status']),
            )) {
      check(seenAssignments.contains(e['event_id']));
    }
    final movements = {
      for (final m in s.rows('loyalty_movements')) m['id'] as String: m,
    };
    final seen = <String>{};
    final adjustments =
        s
            .rows('sale_adjustments')
            .where((a) => a['commercial_active'] == 1)
            .toList()
          ..sort(
            (a, b) => (a['revision'] as int).compareTo(b['revision'] as int),
          );
    for (final sale
        in s.rows('sales').where((r) => r['status'] == 'confirmada')) {
      final e = s.event(sale['created_event_id'] as String);
      if (e == null ||
          ['conflict', 'rejected'].contains(e['delivery_status'])) {
        continue;
      }
      final p = VentaConfirmadaPayload.fromJson(payload(e)),
          loyalty = p.loyalty;
      if (loyalty == null) continue;
      final returns = adjustments
          .where((a) => a['sale_id'] == sale['id'])
          .toList();
      final amounts = LoyaltyLedger.calculate(
        saleEventId: e['event_id'] as String,
        rateMicros: loyalty.program.rateMicros,
        lines: [
          for (final l in p.lines)
            LoyaltyLine(
              id: l.id,
              quantity:
                  l.snapshot.quantity ?? l.snapshot.measuredQuantityAtomic!,
              totalMinor: l.snapshot.totalMinor,
              costMinor: l.snapshot.standardCostMinor == null
                  ? null
                  : LoyaltyCalculator.cost(
                      costMinor: l.snapshot.standardCostMinor!,
                      quantity:
                          l.snapshot.quantity ??
                          l.snapshot.measuredQuantityAtomic!,
                      reference: l.snapshot.quantity == null
                          ? l.snapshot.priceReferenceQuantityAtomic!
                          : 1,
                    ),
            ),
        ],
        returns: [
          for (final a in returns)
            LoyaltyReturn(a['event_id'] as String, [
              for (final l in SaleAdjustmentPayload.fromJson(
                Map<String, Object?>.from(
                  jsonDecode(a['payload_json'] as String) as Map,
                ),
              ).lines)
                LoyaltyReturnLine(
                  l.saleItemId,
                  l.quantityAtomic,
                  l.amountMinor,
                ),
            ]),
        ],
      );
      var state = 'available';
      final program = s.event(loyalty.programEventId);
      if (program == null ||
          ['conflict', 'rejected'].contains(program['delivery_status']) ||
          !LoyaltyProgramSavedPayload.same(
            LoyaltyProgramSavedPayload.fromJson(payload(program)).after,
            loyalty.program,
          )) {
        state = 'program_conflict';
      } else if (loyalty.cardId != null &&
          (assignments[loyalty.cardId]?['cliente_id'] != p.clienteId ||
              assignments[loyalty.cardId]?['created_event_id'] !=
                  loyalty.assignmentEventId)) {
        state = 'card_conflict';
      } else if (p.isCredit) {
        final reductions = s
            .rows('sale_credit_reductions')
            .where((r) => adjustments.any((a) => a['id'] == r['operation_id']));
        final account = CustomerAccount([
          for (final c
              in s
                  .rows('credit_sales')
                  .where(
                    (c) =>
                        c['cliente_id'] == p.clienteId &&
                        !['conflict', 'rejected'].contains(
                          s.event(
                            c['created_event_id'] as String,
                          )?['delivery_status'],
                        ),
                  ))
            AccountEntry(
              id: c['id'] as String,
              eventId: c['created_event_id'] as String,
              amountMinor:
                  (c['amount_minor'] as int) -
                  reductions
                      .where((r) => r['credit_id'] == c['id'])
                      .fold(0, (n, r) => n + (r['amount_minor'] as int)),
              occurredAtMs: c['occurred_at_ms'] as int,
              isPayment: false,
              deliveryStatus: '',
              saleId: c['sale_id'] as String,
            ),
          for (final c
              in s
                  .rows('customer_payments')
                  .where(
                    (c) =>
                        c['cliente_id'] == p.clienteId &&
                        !['conflict', 'rejected'].contains(
                          s.event(
                            c['created_event_id'] as String,
                          )?['delivery_status'],
                        ),
                  ))
            AccountEntry(
              id: c['id'] as String,
              eventId: c['created_event_id'] as String,
              amountMinor: c['amount_minor'] as int,
              occurredAtMs: c['occurred_at_ms'] as int,
              isPayment: true,
              deliveryStatus: '',
            ),
          for (final n
              in s
                  .rows('sale_reconciliation_effects')
                  .where(
                    (n) =>
                        n['ledger'] == 'credit' &&
                        n['target_id'] == p.clienteId &&
                        s.event(n['event_id'] as String)?['delivery_status'] ==
                            'delivered',
                  ))
            AccountEntry(
              id: n['effect_id'] as String,
              eventId: n['event_id'] as String,
              amountMinor: (n['delta'] as int).abs(),
              occurredAtMs:
                  (jsonDecode(n['payload_json'] as String)
                          as Map)['occurred_at_ms']
                      as int,
              isPayment: (n['delta'] as int) > 0,
              deliveryStatus: 'delivered',
              isReconciliation: true,
            ),
        ]);
        if (!account.entries.any(
          (c) => c.saleId == sale['id'] && account.pendingMinor(c) == 0,
        )) {
          state = 'credit_pending';
        }
      }
      for (final amount in amounts.entries) {
        seen.add(amount.key);
        final m = movements[amount.key];
        final source = s.event(amount.key);
        check(m != null && source != null);
        final row = m!;
        check(
          row['sale_id'] == sale['id'] &&
              row['cliente_id'] == p.clienteId &&
              row['points_atoms'] == amount.value.toString() &&
              row['state'] == state &&
              row['kind'] ==
                  (amount.key == e['event_id'] ? 'earn' : 'reverse') &&
              row['partial_cost'] ==
                  (p.lines.any((l) => l.snapshot.standardCostMinor == null)
                      ? 1
                      : 0) &&
              row['version'] == 1 &&
              row['active'] == 1 &&
              row['created_event_id'] == amount.key &&
              row['last_event_id'] == amount.key &&
              row['last_server_sequence'] == source!['server_sequence'],
        );
      }
    }
    check(movements.keys.every(seen.contains));
  }
}
