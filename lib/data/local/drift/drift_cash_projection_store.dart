import '../../../application/sync/payloads/operacion_venta_conciliada_payload.dart';
import 'dart:convert';
import '../../../domain/caja/shared_cash_state.dart';
import 'package:drift/drift.dart';
import '../../../application/sync/models/sync_event.dart';
import '../../../application/sync/payloads/caja_abierta_payload.dart';
import '../../../application/sync/payloads/caja_cerrada_payload.dart';
import '../../../application/sync/payloads/cash_binding_payload.dart';
import '../../../application/sync/payloads/cash_movement_evidence.dart';
import '../../../application/sync/projections/cash_projection_store.dart';
import '../../../application/sync/projections/cash_session_projection.dart';
import 'app_database.dart';

class DriftCashProjectionStore implements CashProjectionStore {
  DriftCashProjectionStore(this.db);
  final AppDatabase db;
  @override
  Future<T> atomic<T>(Future<T> Function() action) => db.transaction(action);
  CashSessionProjection _map(CashSessionRow r) => CashSessionProjection(
    id: r.id,
    active: r.active,
    version: r.version,
    createdEventId: r.createdEventId,
    lastEventId: r.lastEventId,
    lastServerSequence: r.lastServerSequence,
    shared: r.sharedState == null
        ? null
        : SharedCashState.fromJson(
            Map<String, Object?>.from(jsonDecode(r.sharedState!) as Map),
          ),
    deviceId: r.deviceId,
    openedByUserId: r.openedByUserId,
    status: r.status,
    openedAtMs: r.openedAtMs,
    openingMinor: r.openingMinor,
    closedByUserId: r.closedByUserId,
    previousCloseEventId: r.previousCloseEventId,
    close: r.closeSnapshot == null
        ? null
        : CajaCerradaPayload.fromJson(
            Map<String, Object?>.from(jsonDecode(r.closeSnapshot!) as Map),
          ),
  );
  @override
  Future<CashSessionProjection?> find(String id) async {
    final r = await (db.select(
      db.cashSessions,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    return r == null ? null : _map(r);
  }

  @override
  Future<CashSessionProjection?> current(String deviceId) async {
    final rows = await db.select(db.cashSessions).get();
    final occupied = rows
        .map(_map)
        .where(
          (s) => s.shared == null
              ? s.deviceId == deviceId && s.status == 'open'
              : s.shared!.members.containsKey(deviceId) &&
                    (!s.shared!.isFinal ||
                        !s.shared!.finishes.containsKey(deviceId)),
        )
        .toList();
    if (occupied.length > 1) {
      throw StateError(
        'Esta terminal tiene más de una caja activa. Requiere revisión.',
      );
    }
    return occupied.firstOrNull;
  }

  @override
  Future<CashSessionProjection?> latest(String deviceId) async {
    final rows = await db
        .customSelect(
          "SELECT s.id FROM cash_sessions s JOIN events e ON e.event_id=coalesce((SELECT value FROM json_each(s.shared_state,'\$.members') WHERE key=?),s.created_event_id) WHERE s.device_id=? OR EXISTS(SELECT 1 FROM json_each(s.shared_state,'\$.members') WHERE key=?) ORDER BY e.local_sequence DESC LIMIT 1",
          variables: [
            Variable(deviceId),
            Variable(deviceId),
            Variable(deviceId),
          ],
          readsFrom: {db.cashSessions, db.events},
        )
        .get();
    return rows.isEmpty ? null : find(rows.single.read<String>('id'));
  }

  @override
  Future<List<CashMovementEvidence>> movements(String sessionId) async {
    final result =
        (await (db.select(db.cashMovements)
                  ..where((t) => t.sessionId.equals(sessionId))
                  ..orderBy([(t) => OrderingTerm.asc(t.id)]))
                .get())
            .map(
              (r) => CashMovementEvidence(
                movementId: r.id,
                eventId: r.createdEventId!,
                direction: r.direction,
                amountMinor: r.amountMinor,
                sourceType: r.salePaymentId != null
                    ? 'sale_payment'
                    : r.customerPaymentId != null
                    ? 'customer_payment'
                    : r.saleAdjustmentId != null
                    ? 'sale_adjustment'
                    : 'financial_entry',
                sourceId:
                    (r.salePaymentId ??
                    r.customerPaymentId ??
                    r.financialEntryId ??
                    r.saleAdjustmentId)!,
              ),
            )
            .toList();
    for (final r
        in await (db.select(db.saleReconciliationEffects)..where(
              (t) =>
                  t.ledger.equals('cash') &
                  t.cashSessionId.equals(sessionId) &
                  t.appliedLocally.equals(true),
            ))
            .get()) {
      final e = await db.eventDao.obtenerEventoPorId(r.eventId);
      final p = OperacionVentaConciliadaPayload.fromJson(
        Map<String, Object?>.from(jsonDecode(e!.payload) as Map),
      );
      if (e.deliveryStatus == 'delivered' ||
          p.recoveryEffects.any((x) => x.effectId == r.effectId)) {
        result.removeWhere((m) => m.movementId == r.effectId);
        result.add(
          CashMovementEvidence(
            movementId: r.effectId,
            eventId: r.eventId,
            direction: r.delta > 0 ? 'in' : 'out',
            amountMinor: r.delta.abs(),
            sourceType: 'sale_reconciliation',
            sourceId: p.operationId,
          ),
        );
      }
    }
    result.sort((a, b) => a.movementId.compareTo(b.movementId));
    return result;
  }

  @override
  Future<void> insertSession(SyncEvent e, CajaAbiertaPayload p) async {
    await db
        .into(db.cashSessions)
        .insert(
          CashSessionsCompanion.insert(
            sharedState: Value(
              p.sharedName == null
                  ? null
                  : jsonEncode(
                      SharedCashState.initial(
                        p.sharedName!,
                        e.deviceId,
                        e.eventId,
                      ).toJson(),
                    ),
            ),
            id: e.aggregateId,
            deviceId: e.deviceId,
            openedByUserId: e.userId,
            status: 'open',
            openedAtMs: p.openedAtMs,
            openingMinor: p.openingMinor,
            previousCloseEventId: Value(p.previousCloseEventId),
            createdEventId: Value(e.eventId),
            lastEventId: Value(e.eventId),
            lastServerSequence: Value(e.serverSequence),
          ),
        );
  }

  @override
  Future<void> closeSession(SyncEvent e, CajaCerradaPayload p) async {
    await (db.update(
      db.cashSessions,
    )..where((t) => t.id.equals(e.aggregateId))).write(
      CashSessionsCompanion(
        status: const Value('closed'),
        closedByUserId: Value(e.userId),
        closedAtMs: Value(p.closedAtMs),
        countedMinor: Value(p.countedMinor),
        incomeMinor: Value(p.incomeMinor),
        expenseMinor: Value(p.expenseMinor),
        expectedMinor: Value(p.expectedMinor),
        differenceMinor: Value(p.differenceMinor),
        notes: Value(p.notes),
        closeSnapshot: Value(jsonEncode(p.toJson())),
        lastEventId: Value(e.eventId),
        lastServerSequence: Value(e.serverSequence),
        version: const Value(2),
      ),
    );
  }

  @override
  Future<void> insertMovement(
    SyncEvent e,
    CashBindingPayload b,
    CashMovementEvidence p,
  ) async {
    final table = switch (p.sourceType) {
      'sale_payment' => 'sale_payments',
      'customer_payment' => 'customer_payments',
      'sale_adjustment' => 'sale_adjustments',
      _ => 'financial_entries',
    };
    final source = await db
        .customSelect(
          'SELECT * FROM $table WHERE id=?',
          variables: [Variable(p.sourceId)],
        )
        .getSingle();
    if (source.read<String>('method') != 'cash' ||
        source.read<int>('amount_minor') +
                (p.sourceType == 'sale_payment'
                    ? (source.readNullable<int>('cash_rounding_minor') ?? 0)
                    : 0) !=
            p.amountMinor ||
        source.read<String>('created_event_id') != e.eventId ||
        (p.sourceType == 'sale_adjustment' && p.direction != 'out') ||
        (p.sourceType == 'financial_entry' &&
            source.read<String>('direction') != p.direction)) {
      throw StateError('El origen real no coincide con el movimiento.');
    }
    await db
        .into(db.cashMovements)
        .insert(
          CashMovementsCompanion.insert(
            id: p.movementId,
            sessionId: b.sessionId,
            direction: p.direction,
            amountMinor: p.amountMinor,
            salePaymentId: Value(
              p.sourceType == 'sale_payment' ? p.sourceId : null,
            ),
            customerPaymentId: Value(
              p.sourceType == 'customer_payment' ? p.sourceId : null,
            ),
            financialEntryId: Value(
              p.sourceType == 'financial_entry' ? p.sourceId : null,
            ),
            saleAdjustmentId: Value(
              p.sourceType == 'sale_adjustment' ? p.sourceId : null,
            ),
            createdEventId: Value(e.eventId),
            lastEventId: Value(e.eventId),
            lastServerSequence: Value(e.serverSequence),
          ),
        );
  }

  @override
  Future<List<String>> movementEventIds(
    String sessionId,
    String deviceId,
  ) async {
    final rows = await db
        .customSelect(
          'SELECT e.event_id FROM cash_movements m JOIN events e ON e.event_id=m.created_event_id WHERE m.session_id=? AND e.device_id=? ORDER BY e.event_id',
          variables: [Variable(sessionId), Variable(deviceId)],
        )
        .get();
    return rows.map((r) => r.read<String>('event_id')).toList();
  }

  @override
  Future<void> saveShared(
    SyncEvent e,
    SharedCashState state, {
    CajaCerradaPayload? finalClose,
  }) async {
    final prior = await find(e.aggregateId);
    final priorEvent = prior?.lastEventId == null
        ? null
        : await db.eventDao.obtenerEventoPorId(prior!.lastEventId!);
    final preserveLocal =
        finalClose == null &&
        e.serverSequence != null &&
        priorEvent != null &&
        (priorEvent.deliveryStatus == 'pending' ||
            (priorEvent.serverSequence ?? 0) > e.serverSequence!);
    if (finalClose != null) await closeSession(e, finalClose);
    await (db.update(
      db.cashSessions,
    )..where((t) => t.id.equals(e.aggregateId))).write(
      CashSessionsCompanion(
        sharedState: Value(jsonEncode(state.toJson())),
        lastEventId: preserveLocal ? const Value.absent() : Value(e.eventId),
        lastServerSequence: Value(
          e.serverSequence == null
              ? prior?.lastServerSequence
              : ((prior?.lastServerSequence ?? 0) > e.serverSequence!
                    ? prior!.lastServerSequence
                    : e.serverSequence),
        ),
      ),
    );
  }

  @override
  Future<void> acknowledge(String eventId, int sequence) async {
    for (final table in ['cash_sessions', 'cash_movements']) {
      await db.customUpdate(
        'UPDATE $table SET last_server_sequence=? WHERE (created_event_id=? OR last_event_id=?) AND (last_server_sequence IS NULL OR last_server_sequence<?)',
        variables: [
          Variable(sequence),
          Variable(eventId),
          Variable(eventId),
          Variable(sequence),
        ],
        updates: table == 'cash_sessions'
            ? {db.cashSessions}
            : {db.cashMovements},
      );
    }
  }
}
