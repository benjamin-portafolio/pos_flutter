import '../../application/sync/payloads/caja_cerrada_payload.dart';
import 'dart:convert';
import '../../domain/caja/shared_cash_state.dart';
import '../../application/sync/payloads/operacion_venta_conciliada_payload.dart';
import '../../domain/caja/cash_regularization.dart';
import 'package:drift/drift.dart';
import '../../domain/caja/cash_movement.dart';
import '../../domain/caja/cash_session.dart';
import '../../domain/repositories/cash_repository.dart';
import '../local/drift/app_database.dart';

class CashRepositoryImpl implements CashRepository, CashSessionReads {
  CashRepositoryImpl(this.db);
  final AppDatabase db;
  @override
  Stream<List<CashSession>> watchSessions() => _watch();

  @override
  Stream<List<CashSession>> watchSessionSummaries() => _watch(summaries: true);

  @override
  Stream<List<CashSession>> watchSession(String id) => _watch(sessionId: id);

  Stream<List<CashSession>> _watch({
    bool summaries = false,
    String? sessionId,
  }) => db
      .customSelect(
        'SELECT ${summaries ? db.cashSessions.$columns.where((c) => c.$name != 'close_snapshot').map((c) => 's.${c.$name}').join(',') : 's.*'},e.delivery_status,e.rejection_reason FROM cash_sessions s JOIN events e ON e.event_id=s.last_event_id ${sessionId == null ? '' : 'WHERE s.id=?'} ORDER BY s.opened_at_ms DESC,s.id',
        variables: [if (sessionId != null) Variable(sessionId)],
        readsFrom: {
          db.cashSessions,
          db.cashMovements,
          db.events,
          db.salePayments,
          db.saleReconciliationEffects,
        },
      )
      .watch()
      .asyncMap((rows) async {
        final sessions = <CashSession>[];
        final ids = rows
            .where((r) => !summaries || r.read<String>('status') != 'closed')
            .map((r) => r.read<String>('id'))
            .toSet();
        final movementRows = ids.isEmpty
            ? <QueryRow>[]
            : await db
                  .customSelect(
                    'SELECT m.*,e.created_at_local,e.local_sequence,e.device_id AS origin_device_id,e.user_id AS origin_user_id,e.delivery_status,e.rejection_reason,p.sale_id FROM cash_movements m JOIN events e ON e.event_id=m.created_event_id LEFT JOIN sale_payments p ON p.id=m.sale_payment_id JOIN cash_sessions s ON s.id=m.session_id WHERE ${summaries ? "s.status != 'closed'" : '1=1'} ${sessionId == null ? '' : 'AND s.id=?'} ORDER BY e.local_sequence,m.id',
                    variables: [if (sessionId != null) Variable(sessionId)],
                  )
                  .get();
        final movementsBySession = <String, List<QueryRow>>{};
        for (final m in movementRows) {
          movementsBySession
              .putIfAbsent(m.read<String>('session_id'), () => [])
              .add(m);
        }
        final effects = ids.isEmpty
            ? <SaleReconciliationEffect>[]
            : await (db.select(db.saleReconciliationEffects)..where(
                    (t) =>
                        t.ledger.equals('cash') & t.appliedLocally.equals(true),
                  ))
                  .get();
        final effectsBySession = <String, List<SaleReconciliationEffect>>{};
        final eventIds = <String>{};
        final paymentIds = <String>{};
        for (final effect in effects.where(
          (e) => ids.contains(e.cashSessionId),
        )) {
          effectsBySession
              .putIfAbsent(effect.cashSessionId!, () => [])
              .add(effect);
          eventIds.add(effect.eventId);
        }
        final snapshots = <String, CajaCerradaPayload>{};
        if (!summaries) {
          for (final r in rows) {
            final snapshot = r.readNullable<String>('close_snapshot');
            if (snapshot == null) continue;
            final close = CajaCerradaPayload.fromJson(
              Map<String, Object?>.from(jsonDecode(snapshot) as Map),
            );
            snapshots[r.read<String>('id')] = close;
            for (final m in close.movements) {
              eventIds.add(m.eventId);
              if (m.sourceType == 'sale_payment') paymentIds.add(m.sourceId);
            }
          }
        }
        final events = <String, EventRecord>{};
        final payments = <String, String>{};
        // Bounded batches also support older Android SQLite variable limits.
        for (final chunk in _chunks(eventIds)) {
          for (final e in await (db.select(
            db.events,
          )..where((t) => t.eventId.isIn(chunk))).get()) {
            events[e.eventId] = e;
          }
        }
        for (final chunk in _chunks(paymentIds)) {
          for (final p in await (db.select(
            db.salePayments,
          )..where((t) => t.id.isIn(chunk))).get()) {
            payments[p.id] = p.saleId;
          }
        }
        for (final r in rows) {
          final id = r.read<String>('id');
          final items = movementsBySession[id] ?? <QueryRow>[];
          final regularizations = <CashRegularization>[];
          for (final effect
              in effectsBySession[id] ?? <SaleReconciliationEffect>[]) {
            final e = events[effect.eventId];
            final p = OperacionVentaConciliadaPayload.fromJson(
              Map<String, Object?>.from(jsonDecode(e!.payload) as Map),
            );
            regularizations.add(
              CashRegularization(
                effectId: effect.effectId,
                eventId: effect.eventId,
                deltaMinor: effect.delta,
                isRecovery: p.recoveryEffects.any(
                  (x) => x.effectId == effect.effectId,
                ),
                deliveryStatus: e.deliveryStatus,
                affectsExpected: !items.any(
                  (m) => m.read<String>('id') == effect.effectId,
                ),
              ),
            );
          }
          List<CashMovement>? closedMovements;
          final close = snapshots[id];
          if (close != null) {
            closedMovements = [];
            for (final m in close.movements) {
              final e = events[m.eventId];
              final saleId = m.sourceType == 'sale_payment'
                  ? payments[m.sourceId]
                  : null;
              closedMovements.add(
                CashMovement(
                  deviceId: e?.deviceId,
                  userId: e?.userId,
                  id: m.movementId,
                  createdAt: e?.createdAtLocal,
                  localSequence: e?.localSequence,
                  saleId: saleId,
                  eventId: m.eventId,
                  direction: m.direction,
                  amountMinor: m.amountMinor,
                  sourceType: m.sourceType,
                  sourceId: m.sourceId,
                  deliveryStatus: e?.deliveryStatus ?? 'pending',
                  rejectionReason: e?.rejectionReason,
                ),
              );
            }
          }
          sessions.add(
            CashSession(
              shared: r.readNullable<String>('shared_state') == null
                  ? null
                  : SharedCashState.fromJson(
                      Map<String, Object?>.from(
                        jsonDecode(r.read<String>('shared_state')) as Map,
                      ),
                    ),
              regularizations: regularizations,
              closedMovements: closedMovements,
              id: r.read<String>('id'),
              deviceId: r.read<String>('device_id'),
              openedByUserId: r.read<String>('opened_by_user_id'),
              closedByUserId: r.readNullable<String>('closed_by_user_id'),
              status: r.read<String>('status'),
              openedAtMs: r.read<int>('opened_at_ms'),
              closedAtMs: r.readNullable<int>('closed_at_ms'),
              openingMinor: r.read<int>('opening_minor'),
              countedMinor: r.readNullable<int>('counted_minor'),
              notes: r.readNullable<String>('notes'),
              openingEventId: r.read<String>('created_event_id'),
              lastEventId: r.read<String>('last_event_id'),
              deliveryStatus: r.read<String>('delivery_status'),
              rejectionReason: r.readNullable<String>('rejection_reason'),
              closedIncomeMinor: _total(r, 'income_minor'),
              closedExpenseMinor: _total(r, 'expense_minor'),
              closedExpectedMinor: _total(r, 'expected_minor'),
              closedDifferenceMinor: _total(r, 'difference_minor'),
              movements: List.unmodifiable(
                items.map(
                  (m) => CashMovement(
                    deviceId: m.read<String>('origin_device_id'),
                    userId: m.read<String>('origin_user_id'),
                    id: m.read<String>('id'),
                    createdAt: m.read<DateTime>('created_at_local'),
                    localSequence: m.read<int>('local_sequence'),
                    saleId: m.readNullable<String>('sale_id'),
                    eventId: m.read<String>('created_event_id'),
                    direction: m.read<String>('direction'),
                    amountMinor: m.read<int>('amount_minor'),
                    sourceType:
                        m.readNullable<String>('sale_payment_id') != null
                        ? 'sale_payment'
                        : m.readNullable<String>('customer_payment_id') != null
                        ? 'customer_payment'
                        : m.readNullable<String>('sale_adjustment_id') != null
                        ? 'sale_adjustment'
                        : 'financial_entry',
                    sourceId:
                        (m.readNullable<String>('sale_payment_id') ??
                        m.readNullable<String>('customer_payment_id') ??
                        m.readNullable<String>('financial_entry_id') ??
                        m.readNullable<String>('sale_adjustment_id'))!,
                    deliveryStatus: m.read<String>('delivery_status'),
                    rejectionReason: m.readNullable<String>('rejection_reason'),
                  ),
                ),
              ),
            ),
          );
        }
        return sessions;
      });
  Iterable<List<String>> _chunks(Set<String> ids) sync* {
    final values = ids.toList();
    for (var i = 0; i < values.length; i += 500) {
      yield values.sublist(
        i,
        i + 500 > values.length ? values.length : i + 500,
      );
    }
  }

  BigInt? _total(QueryRow r, String name) {
    final v = r.readNullable<String>(name);
    return v == null ? null : BigInt.parse(v);
  }
}
