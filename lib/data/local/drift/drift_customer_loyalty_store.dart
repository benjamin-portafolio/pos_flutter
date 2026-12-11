import '../../../domain/creditos/customer_account.dart';
import '../../../domain/customer_cards/loyalty_ledger.dart';
import 'dart:convert';
import 'package:drift/drift.dart';
import '../../../application/sync/models/sync_event.dart';
import '../../../application/sync/projections/customer_loyalty_store.dart';
import '../../../application/sync/payloads/customer_card_assigned_payload.dart';
import '../../../application/sync/payloads/loyalty_points_redeemed_payload.dart';
import '../../../application/sync/payloads/cliente_venta_borrador_seleccionado_payload.dart';
import '../../../application/sync/payloads/venta_confirmada_payload.dart';
import '../../../application/sync/payloads/loyalty_program_saved_payload.dart';
import '../../../application/sync/payloads/sale_adjustment_payload.dart';
import '../../../domain/customer_cards/customer_card_assignment.dart';
import '../../../domain/customer_cards/loyalty_balance.dart';
import '../../../domain/customer_cards/loyalty_calculator.dart';
import '../../repositories/customer_account_repository_impl.dart';
import 'app_database.dart' hide CustomerCardAssignment;
import 'app_database.dart' as drift show CustomerCardAssignment;

class DriftCustomerLoyaltyStore implements CustomerLoyaltyStore {
  DriftCustomerLoyaltyStore(this.db);
  final AppDatabase db;
  @override
  Future<T> atomic<T>(Future<T> Function() action) => db.transaction(action);
  @override
  Future<SyncEvent?> redemptionEvent(String eventId) async {
    final r = await db.eventDao.obtenerEventoPorId(eventId);
    if (r == null) return null;
    if (r.eventType != LoyaltyPointsRedeemedPayload.eventType) {
      throw StateError('El identificador del canje ya está ocupado.');
    }
    return SyncEvent(
      eventId: r.eventId,
      aggregateType: r.aggregateType,
      aggregateId: r.aggregateId,
      eventType: r.eventType,
      deviceId: r.deviceId,
      userId: r.userId,
      createdAtLocal: r.createdAtLocal,
      createdAtServer: r.createdAtServer,
      baseVersion: r.baseVersion,
      baseServerSequence: r.baseServerSequence,
      serverSequence: r.serverSequence,
      applicationStatus: r.applicationStatus,
      deliveryStatus: r.deliveryStatus,
      payload: Map<String, Object?>.from(jsonDecode(r.payload) as Map),
    );
  }

  @override
  Future<List<String>> redemptionDependencies(String clienteId) async {
    final ids = <String>{
      for (final row in await watchMovements(clienteId).first)
        if (row['state'] == 'available') row['id'] as String,
    };
    // Credit settlement and reconciliation can release points without creating
    // another earn row. Push must wait for those operations as well.
    final payments = await (db.select(
      db.customerPayments,
    )..where((t) => t.clienteId.equals(clienteId))).get();
    final effects =
        await (db.select(db.saleReconciliationEffects)..where(
              (t) => t.ledger.equals('credit') & t.targetId.equals(clienteId),
            ))
            .get();
    ids.addAll(payments.map((p) => p.createdEventId).whereType<String>());
    ids.addAll(effects.map((e) => e.eventId));
    final usable = <String>[];
    for (final id in ids) {
      final event = await db.eventDao.obtenerEventoPorId(id);
      if (event != null &&
          event.applicationStatus == 'applied' &&
          !['conflict', 'rejected'].contains(event.deliveryStatus)) {
        usable.add(id);
      }
    }
    return usable;
  }

  @override
  Future<void> redeem(SyncEvent e, LoyaltyPointsRedeemedPayload p) => atomic(
    () async {
      if (e.aggregateType != LoyaltyPointsRedeemedPayload.aggregateType ||
          e.aggregateId != p.clienteId ||
          e.baseVersion != 1 ||
          e.baseServerSequence != null ||
          p.dependencies.contains(e.eventId)) {
        throw const FormatException('Sobre de canje inválido.');
      }
      final customer = await db.clienteDao.findById(p.clienteId);
      final program = await db.eventDao.obtenerEventoPorId(p.programEventId);
      if (customer?.createdEventId != p.clienteEventId ||
          program == null ||
          program.eventType != LoyaltyProgramSavedPayload.eventType ||
          !LoyaltyProgramSavedPayload.same(
            LoyaltyProgramSavedPayload.fromJson(
              Map<String, Object?>.from(jsonDecode(program.payload) as Map),
            ).after,
            p.program,
          )) {
        throw StateError('Falta el cliente o el programa histórico del canje.');
      }
      // The applied event itself is the immutable debit. Replaying it writes
      // nothing; rebuilding sale projections cannot erase or repeat this debit.
    },
  );
  @override
  Future<CustomerCardAssignment?> card(String code) async {
    final c =
        await (db.select(db.customerCards)
              ..where((t) => t.code.equals(code) & t.active.equals(true)))
            .getSingleOrNull();
    if (c == null) return null;
    final issued = await db.eventDao.obtenerEventoPorId(c.createdEventId!);
    if (issued == null ||
        ['conflict', 'rejected'].contains(issued.deliveryStatus)) {
      return null;
    }
    final a = await (db.select(
      db.customerCardAssignments,
    )..where((t) => t.cardId.equals(c.id))).getSingleOrNull();
    return CustomerCardAssignment(
      cardId: c.id,
      code: c.code,
      issuedEventId: c.createdEventId!,
      clienteId: a?.clienteId,
      assignmentEventId: a?.createdEventId,
    );
  }

  @override
  Future<void> assign(SyncEvent e, CustomerCardAssignedPayload p) =>
      atomic(() async {
        if (e.aggregateId != p.cardId ||
            e.aggregateType != CustomerCardAssignedPayload.aggregateType ||
            e.baseVersion != 1 ||
            e.baseServerSequence != null) {
          throw const FormatException('Sobre de asignación inválido.');
        }
        final c = await (db.select(
          db.customerCards,
        )..where((t) => t.id.equals(p.cardId))).getSingleOrNull();
        final customer = await db.clienteDao.findById(p.clienteId);
        if (c == null ||
            c.createdEventId != p.issuedEventId ||
            customer == null ||
            customer.createdEventId != p.clienteEventId) {
          throw StateError('Falta la tarjeta o el cliente histórico.');
        }
        final prior = await (db.select(
          db.customerCardAssignments,
        )..where((t) => t.id.equals(p.cardId))).getSingleOrNull();
        if (prior != null) {
          if (prior.createdEventId == e.eventId) return;
          throw StateError('La tarjeta ya tiene titular.');
        }
        await db
            .into(db.customerCardAssignments)
            .insert(
              CustomerCardAssignmentsCompanion.insert(
                id: p.cardId,
                cardId: p.cardId,
                clienteId: p.clienteId,
                createdEventId: Value(e.eventId),
                lastEventId: Value(e.eventId),
                lastServerSequence: Value(e.serverSequence),
              ),
            );
        await rebuild();
      });

  /// Remove pending ownership before an official issuance replaces a colliding
  /// local batch. Its sale stays intact and its points retain review evidence.
  Future<void> restoreIssuanceDependents(
    SyncEvent issuance,
  ) => atomic(() async {
    for (final a in await db.select(db.customerCardAssignments).get()) {
      final e = await db.eventDao.obtenerEventoPorId(a.createdEventId!);
      if (e == null || e.deliveryStatus != 'pending') continue;
      final p = CustomerCardAssignedPayload.fromJson(
        Map<String, Object?>.from(jsonDecode(e.payload) as Map),
      );
      if (p.issuedEventId != issuance.eventId) continue;
      await (db.delete(
        db.customerCardAssignments,
      )..where((t) => t.id.equals(a.id))).go();
      await (db.update(
        db.events,
      )..where((t) => t.eventId.equals(e.eventId))).write(
        const EventsCompanion(
          deliveryStatus: Value('conflict'),
          rejectionReason: Value(
            'La emisión de la tarjeta quedó en conflicto. Conserva la compra y revisa sus puntos.',
          ),
        ),
      );
    }
    await rebuild();
  });
  @override
  Future<void> restore(SyncEvent e) => atomic(() async {
    await (db.delete(
      db.customerCardAssignments,
    )..where((t) => t.createdEventId.equals(e.eventId))).go();
    await rebuild();
  });
  @override
  Future<void> acknowledge(SyncEvent e, int sequence) => atomic(() async {
    await (db.update(
      db.customerCardAssignments,
    )..where((t) => t.createdEventId.equals(e.eventId))).write(
      CustomerCardAssignmentsCompanion(lastServerSequence: Value(sequence)),
    );
    await rebuild();
  });
  @override
  Future<ClienteVentaBorradorSeleccionadoPayload?> selection(
    String saleId,
  ) async {
    final rows =
        await (db.select(db.events)
              ..where(
                (t) =>
                    t.aggregateId.equals(saleId) &
                    t.eventType.equals(
                      ClienteVentaBorradorSeleccionadoPayload.eventType,
                    ) &
                    t.applicationStatus.equals('applied'),
              )
              ..orderBy([(t) => OrderingTerm.desc(t.localSequence)])
              ..limit(1))
            .get();
    return rows.isEmpty
        ? null
        : ClienteVentaBorradorSeleccionadoPayload.fromJson(
            Map<String, Object?>.from(jsonDecode(rows.single.payload) as Map),
          );
  }

  @override
  Stream<List<Map<String, Object?>>> watchMovements(String clienteId) => db
      .customSelect(
        '''SELECT id,sale_id,kind,points_atoms,state,partial_cost,occurred_at_ms,
                  NULL AS payload,NULL AS delivery_status,NULL AS rejection_reason
           FROM loyalty_movements WHERE cliente_id = ?
           UNION ALL
           SELECT event_id,NULL,'redeem',NULL,NULL,0,NULL,payload,delivery_status,rejection_reason
           FROM events WHERE aggregate_type = ? AND aggregate_id = ?
             AND event_type = ? AND application_status = 'applied' ''',
        variables: [
          Variable(clienteId),
          Variable(LoyaltyPointsRedeemedPayload.aggregateType),
          Variable(clienteId),
          Variable(LoyaltyPointsRedeemedPayload.eventType),
        ],
        readsFrom: {db.loyaltyMovements, db.events},
      )
      .watch()
      .map((rows) {
        final result = <Map<String, Object?>>[];
        for (final row in rows) {
          final data = row.data;
          if (data['kind'] != 'redeem') {
            result.add({...data, 'partial_cost': data['partial_cost'] == 1});
            continue;
          }
          final p = LoyaltyPointsRedeemedPayload.fromJson(
            Map<String, Object?>.from(
              jsonDecode(data['payload'] as String) as Map,
            ),
          );
          result.add({
            'id': data['id'],
            'sale_id': null,
            'kind': 'redeem',
            'points_atoms': (-p.pointsAtoms).toString(),
            'state': ['conflict', 'rejected'].contains(data['delivery_status'])
                ? 'redemption_conflict'
                : 'available',
            'partial_cost': false,
            'occurred_at_ms': p.occurredAtMs,
            'benefit': p.program.benefit,
            'delivery_status': data['delivery_status'],
            'rejection_reason': data['rejection_reason'],
          });
        }
        result.sort((a, b) {
          final order = (b['occurred_at_ms'] as int).compareTo(
            a['occurred_at_ms'] as int,
          );
          return order != 0
              ? order
              : (a['id'] as String).compareTo(b['id'] as String);
        });
        return result;
      });
  @override
  Stream<LoyaltyBalance> watchBalance(String clienteId) =>
      watchMovements(clienteId).map((rows) {
        BigInt sum(String state) => rows
            .where((r) => r['state'] == state)
            .fold(
              BigInt.zero,
              (n, r) => n + BigInt.parse(r['points_atoms'] as String),
            );
        return LoyaltyBalance(
          available: sum('available'),
          pending: sum('credit_pending'),
          blocked: sum('card_conflict') + sum('program_conflict'),
        );
      });

  /// Only projected sales and commercially active returns count. Conflicting
  /// physical operations remain evidence in their own ledgers, not points.
  @override
  Future<void> rebuild() => _rebuild();

  /// Checkout keeps its atomic points projection without replaying other sales.
  Future<void> rebuildSale(String saleId) => _rebuild(saleId: saleId);

  /// FIFO may settle several sales, but only this customer's credits can change.
  Future<void> rebuildCustomerCredits(String clienteId) =>
      _rebuild(creditCustomerId: clienteId);

  Future<void> _rebuild({
    String? saleId,
    String? creditCustomerId,
  }) => atomic(() async {
    Expression<bool> scope(Expression<String> id) {
      if (saleId != null) return id.equals(saleId);
      if (creditCustomerId != null) {
        return id.isInQuery(
          db.selectOnly(db.creditSales)
            ..addColumns([db.creditSales.saleId])
            ..where(db.creditSales.clienteId.equals(creditCustomerId)),
        );
      }
      return const Constant(true);
    }

    final history = <String, Future<EventRecord?>>{};
    Future<EventRecord?> loadEvent(String? id) => id == null
        ? Future.value(null)
        : history.putIfAbsent(id, () => db.eventDao.obtenerEventoPorId(id));
    bool usable(EventRecord? e) =>
        e != null && !['conflict', 'rejected'].contains(e.deliveryStatus);
    final assignments = <String, Future<drift.CustomerCardAssignment?>>{};
    Future<drift.CustomerCardAssignment?> assignment(String id) =>
        assignments.putIfAbsent(
          id,
          () => (db.select(
            db.customerCardAssignments,
          )..where((t) => t.id.equals(id))).getSingleOrNull(),
        );
    final adjustments =
        (await (db.select(
              db.saleAdjustments,
            )..where((t) => scope(t.saleId))).get())
            .where((a) => a.commercialActive)
            .toList()
          ..sort((a, b) => a.revision.compareTo(b.revision));
    final existing = {
      for (final m in await (db.select(
        db.loyaltyMovements,
      )..where((t) => scope(t.saleId))).get())
        m.id: m,
    };
    final keep = <String>{};
    final accounts = <String, Future<Set<String>>>{};
    Future<Set<String>> settled(String customer) =>
        accounts.putIfAbsent(customer, () async {
          final physical = await CustomerAccountRepositoryImpl(
            db,
          ).watchAccount(customer).first;
          final account = CustomerAccount(
            physical.entries.where(
              (e) => !['conflict', 'rejected'].contains(e.deliveryStatus),
            ),
          );
          return {
            for (final e in account.entries)
              if (!e.isPayment &&
                  account.pendingMinor(e) == 0 &&
                  e.saleId != null)
                e.saleId!,
          };
        });
    for (final sale in await (db.select(
      db.sales,
    )..where((t) => t.status.equals('confirmada') & scope(t.id))).get()) {
      final e = await loadEvent(sale.createdEventId);
      if (!usable(e) || e!.eventType != VentaConfirmadaPayload.eventType) {
        continue;
      }
      final p = VentaConfirmadaPayload.fromJson(
        Map<String, Object?>.from(jsonDecode(e.payload) as Map),
      );
      final loyalty = p.loyalty;
      if (loyalty == null || p.clienteId == null) continue;
      var state = 'available';
      final program = await loadEvent(loyalty.programEventId);
      if (!usable(program) ||
          program!.eventType != LoyaltyProgramSavedPayload.eventType ||
          !LoyaltyProgramSavedPayload.same(
            LoyaltyProgramSavedPayload.fromJson(
              Map<String, Object?>.from(jsonDecode(program.payload) as Map),
            ).after,
            loyalty.program,
          )) {
        state = 'program_conflict';
      } else if (loyalty.cardId != null &&
          ((await assignment(loyalty.cardId!))?.clienteId != p.clienteId ||
              (await assignment(loyalty.cardId!))?.createdEventId !=
                  loyalty.assignmentEventId ||
              !usable(await loadEvent(loyalty.assignmentEventId)))) {
        state = 'card_conflict';
      } else if (p.isCredit &&
          !(await settled(p.clienteId!)).contains(sale.id)) {
        state = 'credit_pending';
      }
      final returns = adjustments.where((a) => a.saleId == sale.id).toList();
      final amounts = LoyaltyLedger.calculate(
        saleEventId: e.eventId,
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
            LoyaltyReturn(a.eventId, [
              for (final l in SaleAdjustmentPayload.fromJson(
                Map<String, Object?>.from(jsonDecode(a.payloadJson) as Map),
              ).lines)
                LoyaltyReturnLine(
                  l.saleItemId,
                  l.quantityAtomic,
                  l.amountMinor,
                ),
            ]),
        ],
      );
      final partial = p.lines.any((l) => l.snapshot.standardCostMinor == null);
      Future<void> save(
        String id,
        String kind,
        BigInt atoms,
        int at,
        int? seq,
      ) async {
        keep.add(id);
        final old = existing[id];
        if (old != null &&
            old.pointsAtoms == atoms.toString() &&
            old.state == state &&
            old.lastServerSequence == seq &&
            old.partialCost == partial) {
          return;
        }
        await db
            .into(db.loyaltyMovements)
            .insertOnConflictUpdate(
              LoyaltyMovementsCompanion.insert(
                id: id,
                saleId: sale.id,
                clienteId: p.clienteId!,
                kind: kind,
                pointsAtoms: atoms.toString(),
                state: state,
                partialCost: partial,
                occurredAtMs: at,
                createdEventId: Value(id),
                lastEventId: Value(id),
                lastServerSequence: Value(seq),
              ),
            );
      }

      await save(
        e.eventId,
        'earn',
        amounts[e.eventId]!,
        e.createdAtLocal.millisecondsSinceEpoch,
        e.serverSequence,
      );
      for (final a in returns) {
        await save(
          a.eventId,
          'reverse',
          amounts[a.eventId]!,
          a.occurredAtMs,
          a.lastServerSequence,
        );
      }
    }
    final remove = existing.keys.where((id) => !keep.contains(id)).toList();
    if (remove.isNotEmpty) {
      await (db.delete(
        db.loyaltyMovements,
      )..where((t) => t.id.isIn(remove))).go();
    }
  });
}
