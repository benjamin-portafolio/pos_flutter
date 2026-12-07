import 'dart:convert';

import 'package:drift/drift.dart';
import '../../../application/sync/models/sync_event.dart';
import '../../../application/sync/models/sync_local_status.dart';
import '../../../application/sync/models/sync_problem.dart';
import '../../../application/sync/models/sync_queue_entry.dart';
import '../../../application/sync/supplier_order_operation.dart';
import '../../../application/sync/payloads/supplier_order_draft_saved_payload.dart';
import '../../../application/sync/sync_event_dependencies.dart';
import '../../../application/sync/sync_status_store.dart';
import 'app_database.dart';

class DriftSyncStatusStore implements SyncStatusStore {
  DriftSyncStatusStore(this._db);

  final AppDatabase _db;

  @override
  Stream<SyncLocalStatus> watch() {
    final events = _db.events;
    final refs = _db.eventRefs;
    final query =
        _db.select(events).join([
            leftOuterJoin(refs, refs.eventId.equalsExp(events.eventId)),
          ])
          ..where(
            events.deliveryStatus.isIn(['pending', 'conflict', 'rejected']) |
                events.applicationStatus.equals('failed'),
          )
          ..orderBy([OrderingTerm.asc(events.localSequence)]);
    return query.watch().asyncMap((results) async {
      final rows = <String, EventRecord>{};
      final uses = <String, List<EventRef>>{};
      for (final result in results) {
        final row = result.readTable(events);
        rows[row.eventId] = row;
        final ref = result.readTableOrNull(refs);
        if (ref != null && ref.relationship == 'uses') {
          (uses[row.eventId] ??= []).add(ref);
        }
      }
      // Una lectura agrupada incluye antecedentes ya entregados, ausentes de
      // la cola. Cancelación, recepción y cierre no repiten el documento.
      final orderIds = rows.values
          .where((e) => SupplierOrderOperation.eventTypes.contains(e.eventType))
          .map((e) => e.aggregateId)
          .toSet();
      final history = orderIds.isEmpty
          ? <EventRecord>[]
          : await (_db.select(events)..where(
                  (e) =>
                      e.aggregateType.equals(
                        SupplierOrderDraftSavedPayload.aggregateType,
                      ) &
                      e.aggregateId.isIn(orderIds) &
                      e.eventType.isIn(SupplierOrderOperation.eventTypes),
                ))
                .get();
      final orderHistory = {for (final row in history) row.eventId: row};
      final byAggregate = <(String, String), Set<String>>{};
      for (final row in rows.values) {
        if (!['pending', 'conflict', 'rejected'].contains(row.deliveryStatus)) {
          continue;
        }
        (byAggregate[(row.aggregateType, row.aggregateId)] ??= {}).add(
          row.eventId,
        );
      }
      final unresolvedIds = rows.values
          .where(
            (row) => [
              'pending',
              'conflict',
              'rejected',
            ].contains(row.deliveryStatus),
          )
          .map((row) => row.eventId)
          .toSet();
      final entries = [
        for (final row in rows.values)
          _entry(
            row,
            unresolvedIds,
            uses[row.eventId] ?? [],
            byAggregate,
            orderHistory,
          ),
      ];
      return SyncLocalStatus(
        pending: entries.where((e) => e.deliveryStatus == 'pending').length,
        entries: List.unmodifiable(entries),
        problems: List.unmodifiable([
          for (final entry in entries)
            if (entry.requiresAttention)
              SyncProblem(
                eventId: entry.eventId,
                eventType: entry.eventType,
                reason:
                    entry.reason ??
                    (entry.applicationStatus == 'failed'
                        ? 'No se pudo aplicar el cambio en este dispositivo.'
                        : entry.deliveryStatus == 'conflict'
                        ? 'El cambio tiene un conflicto con el servidor.'
                        : 'El servidor rechazó el cambio.'),
              ),
        ]),
      );
    });
  }

  SyncQueueEntry _entry(
    EventRecord row,
    Set<String> unresolvedIds,
    List<EventRef> uses,
    Map<(String, String), Set<String>> byAggregate,
    Map<String, EventRecord> orderHistory,
  ) {
    final waiting = <String>{};
    String? inspectionError;
    try {
      final decoded = jsonDecode(row.payload);
      if (decoded is! Map<String, Object?>) {
        throw const FormatException('El contenido no es un objeto JSON.');
      }
      final event = SyncEvent(
        eventId: row.eventId,
        aggregateType: row.aggregateType,
        aggregateId: row.aggregateId,
        eventType: row.eventType,
        deviceId: row.deviceId,
        userId: row.userId,
        createdAtLocal: row.createdAtLocal,
        payload: decoded,
        baseVersion: row.baseVersion,
        baseServerSequence: row.baseServerSequence,
      );
      waiting.addAll(
        SyncEventDependencies.of(event).where(unresolvedIds.contains),
      );
      if (SupplierOrderOperation.eventTypes.contains(row.eventType)) {
        for (final ref in uses) {
          waiting.addAll(byAggregate[(ref.refType, ref.refId)] ?? const {});
        }
      }
      waiting.remove(row.eventId);
    } catch (_) {
      inspectionError =
          'No se pudo interpretar el contrato de este evento. '
          'El contenido original se conserva para revisión.';
    }
    return SyncQueueEntry(
      eventId: row.eventId,
      eventType: row.eventType,
      aggregateType: row.aggregateType,
      aggregateId: row.aggregateId,
      createdAtLocal: row.createdAtLocal,
      localSequence: row.localSequence,
      deliveryStatus: row.deliveryStatus,
      applicationStatus: row.applicationStatus,
      payloadJson: row.payload,
      reason: row.rejectionReason,
      waitingForEventIds: List.unmodifiable(waiting),
      inspectionError: inspectionError,
      supplierOrderDocument: _orderDocument(row, orderHistory),
    );
  }

  SupplierOrderDraftSavedPayload? _orderDocument(
    EventRecord row,
    Map<String, EventRecord> history,
  ) {
    if (!SupplierOrderOperation.eventTypes.contains(row.eventType)) return null;
    final visited = <String>{};
    EventRecord? current = row;
    try {
      while (current != null && visited.add(current.eventId)) {
        if (current.aggregateId != row.aggregateId ||
            current.aggregateType !=
                SupplierOrderDraftSavedPayload.aggregateType) {
          return null;
        }
        final operation = SupplierOrderOperation.decode(
          SyncEvent(
            eventId: current.eventId,
            aggregateType: current.aggregateType,
            aggregateId: current.aggregateId,
            eventType: current.eventType,
            deviceId: current.deviceId,
            userId: current.userId,
            createdAtLocal: current.createdAtLocal,
            payload: jsonDecode(current.payload) as Map<String, Object?>,
            baseVersion: current.baseVersion,
            baseServerSequence: current.baseServerSequence,
          ),
        );
        if (operation.document case final document?) return document;
        current = history[operation.baseEventId];
      }
    } catch (_) {
      // Un antecedente incompleto no debe ocultar la fila ni inventar contexto.
    }
    return null;
  }
}
