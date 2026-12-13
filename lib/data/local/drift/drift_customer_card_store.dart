import 'drift_customer_loyalty_store.dart';
import 'dart:convert';
import 'package:drift/drift.dart';
import '../../../application/sync/models/sync_event.dart';
import '../../../application/sync/payloads/customer_card_batch_issued_payload.dart';
import '../../../application/sync/payloads/loyalty_program_saved_payload.dart';
import '../../../application/sync/projections/customer_card_store.dart';
import '../../../application/sync/projections/loyalty_program_projection.dart';
import '../../../domain/customer_cards/loyalty_program.dart';
import '../../../domain/customer_cards/customer_card.dart';
import '../../../domain/customer_cards/customer_card_batch.dart';
import '../../../domain/customer_cards/customer_card_snapshot.dart';
import '../../../domain/customer_cards/assigned_customer_card.dart';
import 'app_database.dart';

class DriftCustomerCardStore implements CustomerCardStore {
  DriftCustomerCardStore(this.db);
  final AppDatabase db;
  @override
  Stream<List<AssignedCustomerCard>> watchAssignedCards(String clienteId) => db
      .customSelect(
        '''SELECT c.id, c.code, c.position, c.batch_id, b.snapshot_json,
                  a.cliente_id, c.active AS card_active,
                  b.active AS batch_active, a.active AS assignment_active,
                  c.created_event_id AS issued_event_id,
                  a.created_event_id AS assignment_event_id,
                  issuance.delivery_status AS issuance_status,
                  assignment.delivery_status AS assignment_status
           FROM customer_card_assignments a
           JOIN customer_cards c ON c.id = a.card_id
           JOIN customer_card_batches b ON b.id = c.batch_id
           LEFT JOIN events issuance ON issuance.event_id = c.created_event_id
           LEFT JOIN events assignment ON assignment.event_id = a.created_event_id
           WHERE a.cliente_id = ?
           ORDER BY b.occurred_at_ms DESC, c.position, c.id''',
        variables: [Variable(clienteId)],
        readsFrom: {
          db.customerCardAssignments,
          db.customerCards,
          db.customerCardBatches,
          db.events,
        },
      )
      .watch()
      .map(
        (rows) => List.unmodifiable(
          rows.map(
            (r) => AssignedCustomerCard(
              clienteId: r.read<String>('cliente_id'),
              batchId: r.read<String>('batch_id'),
              card: CustomerCard(
                id: r.read<String>('id'),
                code: r.read<String>('code'),
                position: r.read<int>('position'),
              ),
              snapshot: CustomerCardSnapshot.fromJson(
                Map<String, Object?>.from(
                  jsonDecode(r.read<String>('snapshot_json')) as Map,
                ),
              ),
              active:
                  r.read<bool>('card_active') &&
                  r.read<bool>('batch_active') &&
                  r.read<bool>('assignment_active'),
              issuedEventId: r.readNullable<String>('issued_event_id'),
              assignmentEventId: r.readNullable<String>('assignment_event_id'),
              issuanceStatus: r.readNullable<String>('issuance_status'),
              assignmentStatus: r.readNullable<String>('assignment_status'),
            ),
          ),
        ),
      );
  @override
  Future<T> atomic<T>(Future<T> Function() action) => db.transaction(action);
  @override
  Future<LoyaltyProgramProjection?> program() async {
    final row = await db.select(db.loyaltyPrograms).getSingleOrNull();
    return row == null
        ? null
        : LoyaltyProgramProjection(
            id: row.id,
            program: row.programJson == null
                ? null
                : LoyaltyProgram.fromJson(
                    Map<String, Object?>.from(
                      jsonDecode(row.programJson!) as Map,
                    ),
                  ),
            active: row.active,
            version: row.version,
            createdEventId: row.createdEventId,
            lastEventId: row.lastEventId,
            lastServerSequence: row.lastServerSequence,
          );
  }

  @override
  Future<void> saveProgram(LoyaltyProgramProjection p) async {
    await db
        .into(db.loyaltyPrograms)
        .insertOnConflictUpdate(
          LoyaltyProgramsCompanion.insert(
            id: p.id,
            programJson: Value(
              p.program == null ? null : jsonEncode(p.program!.toJson()),
            ),
            version: Value(p.version),
            active: Value(p.active),
            createdEventId: Value(p.createdEventId),
            lastEventId: Value(p.lastEventId),
            lastServerSequence: Value(p.lastServerSequence),
          ),
        );
  }

  @override
  Future<CustomerCardBatch?> batch(String id) => atomic(() async {
    final row = await (db.select(
      db.customerCardBatches,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (row == null) {
      final events =
          await (db.select(db.events)
                ..where(
                  (t) =>
                      t.aggregateId.equals(id) &
                      t.eventType.equals(
                        CustomerCardBatchIssuedPayload.eventType,
                      ) &
                      t.deliveryStatus.isIn(['conflict', 'rejected']),
                )
                ..orderBy([(t) => OrderingTerm.desc(t.localSequence)])
                ..limit(1))
              .get();
      if (events.isEmpty) return null;
      final e = events.single,
          p = CustomerCardBatchIssuedPayload.fromJson(
            Map<String, Object?>.from(jsonDecode(e.payload) as Map),
          );
      return CustomerCardBatch(
        id: id,
        snapshot: p.snapshot,
        cards: p.cards,
        deviceId: e.deviceId,
        occurredAtMs: p.occurredAtMs,
        eventId: e.eventId,
        deliveryStatus: e.deliveryStatus,
      );
    }
    final cards =
        await (db.select(db.customerCards)
              ..where((t) => t.batchId.equals(id))
              ..orderBy([(t) => OrderingTerm.asc(t.position)]))
            .get();
    final e = await (db.select(
      db.events,
    )..where((t) => t.eventId.equals(row.createdEventId!))).getSingleOrNull();
    return CustomerCardBatch(
      id: id,
      snapshot: CustomerCardSnapshot.fromJson(
        Map<String, Object?>.from(jsonDecode(row.snapshotJson) as Map),
      ),
      cards: List.unmodifiable(
        cards.map(
          (c) => CustomerCard(id: c.id, code: c.code, position: c.position),
        ),
      ),
      deviceId: row.deviceId,
      occurredAtMs: row.occurredAtMs,
      eventId: row.createdEventId!,
      deliveryStatus: e?.deliveryStatus ?? 'synced',
    );
  });
  @override
  Stream<List<CustomerCardBatch>> watchBatches() => db
      .customSelect(
        "SELECT id,occurred_at_ms FROM customer_card_batches UNION ALL SELECT aggregate_id id,created_at_local*1000 occurred_at_ms FROM events WHERE event_type='customer_card_batch_issued' AND delivery_status IN ('conflict','rejected') AND NOT EXISTS(SELECT 1 FROM customer_card_batches b WHERE b.id=events.aggregate_id) ORDER BY occurred_at_ms DESC,id",
        readsFrom: {
          db.customerCardBatches,
          db.customerCards,
          db.events,
          db.customerCardDocuments,
        },
      )
      .watch()
      .asyncMap(
        (rows) async => [
          for (final row in rows) (await batch(row.read<String>('id')))!,
        ],
      );
  @override
  Future<void> insertBatch(
    SyncEvent e,
    CustomerCardBatchIssuedPayload p,
  ) => atomic(() async {
    if (e.serverSequence == null) {
      final historical = await db
          .customSelect(
            "SELECT payload FROM events WHERE event_type=? AND event_id<>?",
            variables: [
              Variable(CustomerCardBatchIssuedPayload.eventType),
              Variable(e.eventId),
            ],
          )
          .get();
      final codes = p.cards.map((c) => c.code).toSet(),
          ids = p.cards.map((c) => c.id).toSet();
      for (final row in historical) {
        final prior = CustomerCardBatchIssuedPayload.fromJson(
          Map<String, Object?>.from(
            jsonDecode(row.read<String>('payload')) as Map,
          ),
        );
        if (prior.cards.any(
          (c) => codes.contains(c.code) || ids.contains(c.id),
        )) {
          throw StateError(
            'Código reservado por una emisión anterior, incluso si fue rechazada.',
          );
        }
      }
    }
    await db
        .into(db.customerCardBatches)
        .insert(
          CustomerCardBatchesCompanion.insert(
            id: p.intentId,
            intentId: p.intentId,
            snapshotJson: jsonEncode(p.snapshot.toJson()),
            occurredAtMs: p.occurredAtMs,
            deviceId: e.deviceId,
            cardCount: p.cards.length,
            createdEventId: Value(e.eventId),
            lastEventId: Value(e.eventId),
            lastServerSequence: Value(e.serverSequence),
          ),
        );
    await db.batch(
      (b) => b.insertAll(db.customerCards, [
        for (final c in p.cards)
          CustomerCardsCompanion.insert(
            id: c.id,
            batchId: p.intentId,
            code: c.code,
            position: c.position,
            createdEventId: Value(e.eventId),
            lastEventId: Value(e.eventId),
            lastServerSequence: Value(e.serverSequence),
          ),
      ]),
    );
  });
  @override
  Future<void> acknowledge(SyncEvent e, int sequence) async {
    if (e.eventType == LoyaltyProgramSavedPayload.eventType) {
      await (db.update(db.loyaltyPrograms)..where(
            (t) =>
                t.id.equals(e.aggregateId) &
                (t.lastServerSequence.isNull() |
                    t.lastServerSequence.isSmallerThanValue(sequence)),
          ))
          .write(LoyaltyProgramsCompanion(lastServerSequence: Value(sequence)));
    } else {
      await (db.update(
        db.customerCardBatches,
      )..where((t) => t.id.equals(e.aggregateId))).write(
        CustomerCardBatchesCompanion(lastServerSequence: Value(sequence)),
      );
      await (db.update(db.customerCards)
            ..where((t) => t.batchId.equals(e.aggregateId)))
          .write(CustomerCardsCompanion(lastServerSequence: Value(sequence)));
    }
  }

  @override
  Future<void> restore(SyncEvent e) => atomic(() async {
    if (e.eventType == CustomerCardBatchIssuedPayload.eventType) {
      // Printed evidence remains in events/documents. Only the losing projection is
      // removed, allowing the official holder of a colliding code to converge.
      final rows =
          await (db.select(db.customerCardBatches)..where(
                (t) =>
                    t.id.equals(e.aggregateId) &
                    t.createdEventId.equals(e.eventId),
              ))
              .get();
      if (rows.isEmpty) return;
      await DriftCustomerLoyaltyStore(db).restoreIssuanceDependents(e);
      await (db.delete(
        db.customerCards,
      )..where((t) => t.batchId.equals(e.aggregateId))).go();
      await (db.delete(
        db.customerCardBatches,
      )..where((t) => t.id.equals(e.aggregateId))).go();
      return;
    }
    await DriftCustomerLoyaltyStore(db).rebuild();
    final current = await program();
    if (current?.lastEventId != e.eventId) return;
    final p = LoyaltyProgramSavedPayload.fromJson(e.payload);
    if (p.baseEventId == null) {
      await db.delete(db.loyaltyPrograms).go();
      return;
    }
    final base = await (db.select(
      db.events,
    )..where((t) => t.eventId.equals(p.baseEventId!))).getSingleOrNull();
    await saveProgram(
      LoyaltyProgramProjection(
        id: e.aggregateId,
        program: p.before,
        version: e.baseVersion!,
        createdEventId: current!.createdEventId,
        lastEventId: p.baseEventId,
        lastServerSequence: base?.serverSequence ?? e.baseServerSequence,
      ),
    );
  });
}
