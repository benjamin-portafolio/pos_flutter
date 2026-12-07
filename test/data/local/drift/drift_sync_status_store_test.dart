import 'dart:convert';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:pos_flutter/application/sync/payloads/categoria_actualizada_payload.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/drift/drift_sync_status_store.dart';
import 'package:pos_flutter/application/sync/payloads/supplier_order_draft_saved_payload.dart';
import 'package:pos_flutter/application/sync/payloads/supplier_order_confirmed_payload.dart';
import 'package:pos_flutter/application/sync/payloads/supplier_order_cancelled_payload.dart';
import '../../../support/sync_queue_order_fixture.dart';

void main() {
  test(
    'observa pendientes e incidencias incluso con secuencia remota',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      final store = DriftSyncStatusStore(db);
      for (final (id, delivery, application) in [
        ('p', 'pending', 'applied'),
        ('c', 'conflict', 'applied'),
        ('r', 'rejected', 'applied'),
        ('f', 'delivered', 'failed'),
        ('d', 'delivered', 'applied'),
        ('l', 'not_required', 'applied'),
      ]) {
        await db
            .into(db.events)
            .insert(
              EventsCompanion.insert(
                eventId: id,
                aggregateType: 'test',
                aggregateId: id,
                eventType: 'test',
                deviceId: 'device',
                userId: 'user',
                createdAtLocal: DateTime.now(),
                payload: '{}',
                deliveryStatus: Value(delivery),
                applicationStatus: Value(application),
                serverSequence: const Value(1),
              ),
            );
      }
      final initial = await store.watch().first;
      expect(initial.pending, 1);
      expect(
        initial.problems.map((p) => p.eventId),
        unorderedEquals(['c', 'r', 'f']),
      );
      final next = store.watch().firstWhere((s) => s.pending == 0);
      await (db.update(db.events)..where((e) => e.eventId.equals('p'))).write(
        const EventsCompanion(deliveryStatus: Value('delivered')),
      );
      expect((await next).problems.length, 3);
    },
  );
  test(
    'detalle conserva orden, contenido y dependencias sin duplicar refs',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      for (final (id, type, payload) in [
        ('base', 'test', '{}'),
        (
          'edit',
          CategoriaActualizadaPayload.eventType,
          jsonEncode({
            'base_event_id': 'base',
            'changed_fields': ['name'],
            'changes': {
              'name': {'from': 'A', 'to': 'B'},
            },
          }),
        ),
        ('broken', 'test', '{invalid'),
      ]) {
        await db
            .into(db.events)
            .insert(
              EventsCompanion.insert(
                eventId: id,
                aggregateType: 'category',
                aggregateId: id,
                eventType: type,
                deviceId: 'device',
                userId: 'user',
                createdAtLocal: DateTime(2026, 12, 7),
                payload: payload,
              ),
            );
      }
      for (final refId in ['one', 'two']) {
        await db
            .into(db.eventRefs)
            .insert(
              EventRefsCompanion.insert(
                eventRefId: refId,
                eventId: 'edit',
                refType: 'category',
                refId: 'base',
                relationship: 'uses',
                source: 'local_pending',
              ),
            );
      }
      final store = DriftSyncStatusStore(db);
      final initial = await store.watch().first;
      expect(initial.pending, 3);
      expect(initial.entries.map((e) => e.eventId), ['base', 'edit', 'broken']);
      expect(initial.entries[1].waitingForEventIds, ['base']);
      expect(initial.entries[1].inspectionError, isNull);
      expect(initial.entries[1].aggregateId, 'edit');
      expect(initial.entries[2].payloadJson, '{invalid');
      expect(initial.entries[2].inspectionError, isNotNull);
      final next = store.watch().firstWhere((s) => s.pending == 2);
      await (db.update(
        db.events,
      )..where((e) => e.eventId.equals('base'))).write(
        const EventsCompanion(
          deliveryStatus: Value('delivered'),
          applicationStatus: Value('failed'),
        ),
      );
      final updated = await next;
      expect(
        updated.entries
            .singleWhere((e) => e.eventId == 'edit')
            .waitingForEventIds,
        isEmpty,
      );
      expect(updated.problems.single.eventId, 'base');
      expect((await db.select(db.events).get()).length, 3);
      expect((await db.select(db.eventRefs).get()).length, 2);
    },
  );
  test(
    'cancelación recupera su documento confirmado aunque ya esté entregado y exista otro posterior',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await _orderEvent(
        db,
        SyncQueueOrderFixture.draftEventId,
        SupplierOrderDraftSavedPayload.eventType,
        SyncQueueOrderFixture.document().toJson(),
        version: 1,
        status: 'delivered',
      );
      await _orderEvent(
        db,
        SyncQueueOrderFixture.confirmedEventId,
        SupplierOrderConfirmedPayload.eventType,
        SyncQueueOrderFixture.confirmed().toJson(),
        version: 2,
        status: 'delivered',
      );
      await _orderEvent(
        db,
        SyncQueueOrderFixture.cancelledEventId,
        SupplierOrderCancelledPayload.eventType,
        SyncQueueOrderFixture.cancelled().toJson(),
        version: 3,
      );
      await _orderEvent(
        db,
        '10000000-0000-4000-8000-000000000006',
        SupplierOrderDraftSavedPayload.eventType,
        SyncQueueOrderFixture.document(
          name: 'Nombre de otra edición',
          baseEventId: SyncQueueOrderFixture.confirmedEventId,
        ).toJson(),
        version: 3,
        status: 'delivered',
      );
      final status = await DriftSyncStatusStore(db).watch().first;
      expect(status.pending, 1);
      final entry = status.entries.single;
      expect(
        entry.supplierOrderDocument!.orderId,
        SyncQueueOrderFixture.orderId,
      );
      expect(
        entry.supplierOrderDocument!.supplierNameSnapshot,
        SyncQueueOrderFixture.supplierName,
      );
      expect(
        entry.supplierOrderDocument!.items.single.productNameSnapshot,
        'Agua',
      );
      expect(
        entry.payloadJson,
        jsonEncode(SyncQueueOrderFixture.cancelled().toJson()),
      );
      expect((await db.select(db.events).get()).length, 4);
    },
  );

  test(
    'antecedente ausente conserva la fila y su llegada entregada actualiza la descripción',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await _orderEvent(
        db,
        SyncQueueOrderFixture.cancelledEventId,
        SupplierOrderCancelledPayload.eventType,
        SyncQueueOrderFixture.cancelled(
          base: SyncQueueOrderFixture.draftEventId,
        ).toJson(),
        version: 2,
      );
      final store = DriftSyncStatusStore(db);
      expect(
        (await store.watch().first).entries.single.supplierOrderDocument,
        isNull,
      );
      final updated = store.watch().firstWhere(
        (s) => s.entries.single.supplierOrderDocument != null,
      );
      await _orderEvent(
        db,
        SyncQueueOrderFixture.draftEventId,
        SupplierOrderDraftSavedPayload.eventType,
        SyncQueueOrderFixture.document().toJson(),
        version: 1,
        status: 'delivered',
      );
      expect(
        (await updated.timeout(
          const Duration(seconds: 2),
        )).entries.single.supplierOrderDocument!.supplierNameSnapshot,
        SyncQueueOrderFixture.supplierName,
      );
    },
  );

  test(
    'un ciclo de antecedentes no bloquea la consulta ni inventa el proveedor',
    () async {
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      addTearDown(db.close);
      await _orderEvent(
        db,
        SyncQueueOrderFixture.cancelledEventId,
        SupplierOrderCancelledPayload.eventType,
        SyncQueueOrderFixture.cancelled(
          base: SyncQueueOrderFixture.confirmedEventId,
        ).toJson(),
        version: 3,
      );
      await _orderEvent(
        db,
        SyncQueueOrderFixture.confirmedEventId,
        SupplierOrderCancelledPayload.eventType,
        SyncQueueOrderFixture.cancelled(
          base: SyncQueueOrderFixture.cancelledEventId,
        ).toJson(),
        version: 2,
      );
      final status = await DriftSyncStatusStore(db).watch().first;
      expect(status.pending, 2);
      expect(
        status.entries.every((e) => e.supplierOrderDocument == null),
        isTrue,
      );
    },
  );
}

Future<void> _orderEvent(
  AppDatabase db,
  String id,
  String type,
  Map<String, Object?> payload, {
  required int version,
  String status = 'pending',
}) async {
  await db
      .into(db.events)
      .insert(
        EventsCompanion.insert(
          eventId: id,
          aggregateType: SupplierOrderDraftSavedPayload.aggregateType,
          aggregateId: SyncQueueOrderFixture.orderId,
          eventType: type,
          deviceId: 'device',
          userId: 'user',
          createdAtLocal: DateTime(2026, 12, 7),
          payload: jsonEncode(payload),
          baseVersion: Value(version),
          deliveryStatus: Value(status),
        ),
      );
}
