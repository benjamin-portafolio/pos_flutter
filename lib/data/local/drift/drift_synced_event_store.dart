import '../../../application/recovery/recovery_json.dart';
import '../../../application/sync/payloads/recurso_inventario_eliminado_payload.dart';
import '../../../application/sync/sale_adjustment_sync_contract.dart';
import '../../../application/commands/ventas/sale_adjustment_command_contract.dart';
import 'package:drift/drift.dart';

import '../../../application/sync/models/sync_event.dart';
import '../../../application/sync/synced_event_store.dart';
import 'app_database.dart';

class DriftSyncedEventStore implements SyncedEventStore {
  DriftSyncedEventStore({required AppDatabase db}) : _db = db;

  final AppDatabase _db;

  @override
  Future<void> applySyncedEvents(
    List<SyncEvent> events, {
    required Future<void> Function(SyncEvent event) applyEvent,
    required Future<void> Function(SyncEvent event) acknowledgeEcho,
    Future<void> Function(SyncEvent event)? prepareEvent,
    Future<void> Function()? afterApply,
  }) async {
    if (events.isEmpty) {
      if (afterApply != null) {
        await _db.transaction(afterApply);
      }
      return;
    }

    await _db.transaction(() async {
      for (final event in events) {
        // Un evento ya aplicado puede volver como eco después de que otras
        // acciones locales hayan avanzado la proyección.
        final prior = await _db.eventDao.obtenerEventoPorId(event.eventId);
        if (prior != null &&
            (SaleAdjustmentSyncContract.supports(prior.eventType) ||
                SaleAdjustmentSyncContract.supports(event.eventType)) &&
            !SaleAdjustmentCommandContract.sameIntention(
              SaleAdjustmentDao.event(prior),
              event,
            )) {
          throw StateError('Eco de ajuste con contenido incompatible.');
        }
        if (prior != null &&
            [prior.aggregateType, event.aggregateType].any(
              (t) => [
                'customer_card_batch',
                'loyalty_program',
                'customer_card_assignment',
              ].contains(t),
            )) {
          final old = SaleAdjustmentDao.event(prior);
          if (old.aggregateType != event.aggregateType ||
              old.aggregateId != event.aggregateId ||
              old.eventType != event.eventType ||
              old.deviceId != event.deviceId ||
              old.userId != event.userId ||
              old.baseVersion != event.baseVersion ||
              old.createdAtLocal.millisecondsSinceEpoch !=
                  event.createdAtLocal.millisecondsSinceEpoch ||
              recoveryCanonical(old.payload) !=
                  recoveryCanonical(event.payload)) {
            throw StateError(
              'Eco de tarjetas/programa con intención incompatible.',
            );
          }
        }
        final alreadyAppliedLocally = await _isAlreadyApplied(event.eventId);
        if (!alreadyAppliedLocally && prepareEvent != null) {
          await prepareEvent(event);
        }
        await _upsertSyncedEvent(event, echo: alreadyAppliedLocally);
        await _markEventRefsSynced(event);
        if (alreadyAppliedLocally) {
          await acknowledgeEcho(event);
        } else {
          await applyEvent(event);
        }
      }

      if (afterApply != null) {
        await afterApply();
      }
    });
  }

  Future<void> _upsertSyncedEvent(SyncEvent event, {required bool echo}) async {
    if (echo) {
      await (_db.update(
        _db.events,
      )..where((t) => t.eventId.equals(event.eventId))).write(
        EventsCompanion(
          serverSequence: Value(event.serverSequence),
          baseServerSequence: Value(event.baseServerSequence),
          createdAtServer: Value(event.createdAtServer),
          deliveryStatus: const Value('delivered'),
          rejectionReason: Value(event.rejectionReason),
        ),
      );
      return;
    }
    final insert = EventsCompanion.insert(
      eventId: event.eventId,
      aggregateType: event.aggregateType,
      aggregateId: event.aggregateId,
      eventType: event.eventType,
      deviceId: event.deviceId,
      userId: event.userId,
      serverSequence: Value(event.serverSequence),
      baseServerSequence: Value(event.baseServerSequence),
      baseVersion: Value(event.baseVersion),
      createdAtLocal: event.createdAtLocal,
      createdAtServer: Value(event.createdAtServer),
      payload: event.payloadJson,
      applicationStatus: const Value('applied'),
      deliveryStatus: const Value('delivered'),
      rejectionReason: Value(event.rejectionReason),
    );

    await _db.into(_db.events).insert(insert, mode: InsertMode.insertOrIgnore);
    await (_db.update(
      _db.events,
    )..where((t) => t.eventId.equals(event.eventId))).write(
      EventsCompanion(
        aggregateType: Value(event.aggregateType),
        aggregateId: Value(event.aggregateId),
        eventType: Value(event.eventType),
        deviceId: Value(event.deviceId),
        userId: Value(event.userId),
        serverSequence: Value(event.serverSequence),
        baseServerSequence: Value(event.baseServerSequence),
        baseVersion: Value(event.baseVersion),
        createdAtLocal: Value(event.createdAtLocal),
        createdAtServer: Value(event.createdAtServer),
        payload: Value(event.payloadJson),
        applicationStatus: const Value('applied'),
        deliveryStatus: const Value('delivered'),
        rejectionReason: Value(event.rejectionReason),
      ),
    );
  }

  Future<bool> _isAlreadyApplied(String eventId) async {
    final existing = await (_db.select(
      _db.events,
    )..where((event) => event.eventId.equals(eventId))).getSingleOrNull();
    if (existing?.applicationStatus != 'applied') return false;
    if ([
          'customer_card_batch',
          'loyalty_program',
        ].contains(existing!.aggregateType) &&
        ['conflict', 'rejected'].contains(existing.deliveryStatus)) {
      return false;
    }
    if (existing.eventType == RecursoInventarioEliminadoPayload.eventType) {
      // Una baja optimista pudo haberse restaurado mientras se recibía una
      // página anterior del historial. Su aceptación posterior debe aplicarse,
      // no reducirse a un eco de metadatos sobre el recurso reactivado.
      final item = await (_db.select(
        _db.inventoryItems,
      )..where((row) => row.id.equals(existing.aggregateId))).getSingleOrNull();
      return item != null && !item.active && item.lastEventId == eventId;
    }
    return true;
  }

  Future<void> _markEventRefsSynced(SyncEvent event) async {
    final serverSequence = event.serverSequence;
    if (serverSequence == null) return;

    await (_db.update(
      _db.eventRefs,
    )..where((ref) => ref.eventId.equals(event.eventId))).write(
      EventRefsCompanion(
        serverSequence: Value(serverSequence),
        source: const Value('server'),
      ),
    );
  }
}
