// Frozen pre-optimization implementation for equivalence and measurement.
import 'package:pos_flutter/application/sync/payloads/caja_cerrada_payload.dart';
import 'dart:convert';
import 'package:pos_flutter/domain/caja/shared_cash_state.dart';
import 'package:pos_flutter/application/sync/payloads/operacion_venta_conciliada_payload.dart';
import 'package:pos_flutter/domain/caja/cash_regularization.dart';
import 'package:drift/drift.dart';
import 'package:pos_flutter/domain/caja/cash_movement.dart';
import 'package:pos_flutter/domain/caja/cash_session.dart';
import 'package:pos_flutter/domain/repositories/cash_repository.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';

class BaselineCashRepositoryImpl implements CashRepository {
  BaselineCashRepositoryImpl(this.db);
  final AppDatabase db;
  @override
  Stream<List<CashSession>> watchSessions() => db
      .customSelect(
        'SELECT s.*,e.delivery_status,e.rejection_reason FROM cash_sessions s JOIN events e ON e.event_id=s.last_event_id ORDER BY s.opened_at_ms DESC,s.id',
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
        for (final r in rows) {
          final items = await db
              .customSelect(
                'SELECT m.*,e.created_at_local,e.local_sequence,e.device_id AS origin_device_id,e.user_id AS origin_user_id,e.delivery_status,e.rejection_reason,p.sale_id FROM cash_movements m JOIN events e ON e.event_id=m.created_event_id LEFT JOIN sale_payments p ON p.id=m.sale_payment_id WHERE m.session_id=? ORDER BY e.local_sequence,m.id',
                variables: [Variable(r.read<String>('id'))],
                readsFrom: {db.cashMovements, db.events, db.salePayments},
              )
              .get();
          final regularizations = <CashRegularization>[];
          for (final effect
              in await (db.select(db.saleReconciliationEffects)..where(
                    (t) =>
                        t.ledger.equals('cash') &
                        t.cashSessionId.equals(r.read<String>('id')) &
                        t.appliedLocally.equals(true),
                  ))
                  .get()) {
            final e = await db.eventDao.obtenerEventoPorId(effect.eventId);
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
          final closeSnapshot = r.readNullable<String>('close_snapshot');
          if (closeSnapshot != null) {
            final close = CajaCerradaPayload.fromJson(
              Map<String, Object?>.from(jsonDecode(closeSnapshot) as Map),
            );
            closedMovements = [];
            for (final m in close.movements) {
              final e = await db.eventDao.obtenerEventoPorId(m.eventId);
              final payment = m.sourceType == 'sale_payment'
                  ? await (db.select(
                      db.salePayments,
                    )..where((t) => t.id.equals(m.sourceId))).getSingleOrNull()
                  : null;
              closedMovements.add(
                CashMovement(
                  deviceId: e?.deviceId,
                  userId: e?.userId,
                  id: m.movementId,
                  createdAt: e?.createdAtLocal,
                  localSequence: e?.localSequence,
                  saleId: payment?.saleId,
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
  BigInt? _total(QueryRow r, String name) {
    final v = r.readNullable<String>(name);
    return v == null ? null : BigInt.parse(v);
  }
}
