import '../../../domain/creditos/customer_account.dart';
import '../../../domain/customer_cards/loyalty_ledger.dart';
import 'dart:convert';
import 'package:drift/drift.dart';
import '../../../application/sync/models/sync_event.dart';
import '../../../application/sync/projections/customer_loyalty_store.dart';
import '../../../application/sync/payloads/customer_card_assigned_payload.dart';
import '../../../application/sync/payloads/cliente_venta_borrador_seleccionado_payload.dart';
import '../../../application/sync/payloads/venta_confirmada_payload.dart';
import '../../../application/sync/payloads/loyalty_program_saved_payload.dart';
import '../../../application/sync/payloads/sale_adjustment_payload.dart';
import '../../../domain/customer_cards/customer_card_assignment.dart';
import '../../../domain/customer_cards/loyalty_balance.dart';
import '../../../domain/customer_cards/loyalty_calculator.dart';
import '../../repositories/customer_account_repository_impl.dart';
import 'app_database.dart' hide CustomerCardAssignment;

class DriftCustomerLoyaltyStore implements CustomerLoyaltyStore {
  DriftCustomerLoyaltyStore(this.db);
  final AppDatabase db;
  @override
  Future<T> atomic<T>(Future<T> Function() action) => db.transaction(action);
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
  Stream<List<Map<String, Object?>>> watchMovements(String clienteId) =>
      (db.select(db.loyaltyMovements)
            ..where((t) => t.clienteId.equals(clienteId))
            ..orderBy([
              (t) => OrderingTerm.desc(t.occurredAtMs),
              (t) => OrderingTerm.asc(t.id),
            ]))
          .watch()
          .map(
            (rows) => [
              for (final r in rows)
                {
                  'id': r.id,
                  'sale_id': r.saleId,
                  'kind': r.kind,
                  'points_atoms': r.pointsAtoms,
                  'state': r.state,
                  'partial_cost': r.partialCost,
                  'occurred_at_ms': r.occurredAtMs,
                },
            ],
          );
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
  Future<void> rebuild() => atomic(() async {
    final history = <String, Future<EventRecord?>>{};
    Future<EventRecord?> loadEvent(String? id) => id == null
        ? Future.value(null)
        : history.putIfAbsent(id, () => db.eventDao.obtenerEventoPorId(id));
    bool usable(EventRecord? e) =>
        e != null && !['conflict', 'rejected'].contains(e.deliveryStatus);
    final assignments = {
      for (final a in await db.select(db.customerCardAssignments).get())
        a.cardId: a,
    };
    final adjustments =
        (await db.select(db.saleAdjustments).get())
            .where((a) => a.commercialActive)
            .toList()
          ..sort((a, b) => a.revision.compareTo(b.revision));
    final existing = {
      for (final m in await db.select(db.loyaltyMovements).get()) m.id: m,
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
    )..where((t) => t.status.equals('confirmada'))).get()) {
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
          (assignments[loyalty.cardId]?.clienteId != p.clienteId ||
              assignments[loyalty.cardId]?.createdEventId !=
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
