import 'package:drift/drift.dart';
import '../../../application/sync/models/sync_event.dart';
import '../../../application/sync/payloads/supplier_order_layout_saved_payload.dart';
import '../../../application/sync/projections/supplier_order_layout_projection.dart';
import '../../../application/sync/projections/supplier_order_layout_store.dart';
import 'app_database.dart';

class DriftSupplierOrderLayoutStore implements SupplierOrderLayoutStore {
  DriftSupplierOrderLayoutStore(this.db);
  final AppDatabase db;
  @override
  Future<T> atomic<T>(Future<T> Function() action) => db.transaction(action);
  @override
  Future<SupplierOrderLayoutProjection?> find(String id) => atomic(() async {
    final row = await (db.select(
      db.supplierOrderLayouts,
    )..where((t) => t.id.equals(id))).getSingleOrNull();
    if (row == null) return null;
    final items =
        await (db.select(db.supplierOrderLayoutItems)
              ..where((t) => t.layoutId.equals(id))
              ..orderBy([(t) => OrderingTerm.asc(t.position)]))
            .get();
    return SupplierOrderLayoutProjection(
      id: id,
      variantIds: items.map((v) => v.variantId).toList(),
      active: row.active,
      version: row.version,
      createdEventId: row.createdEventId,
      lastEventId: row.lastEventId,
      lastServerSequence: row.lastServerSequence,
    );
  });
  @override
  Stream<SupplierOrderLayoutProjection?> watch(String id) => db
      .customSelect(
        'SELECT 1',
        readsFrom: {db.supplierOrderLayouts, db.supplierOrderLayoutItems},
      )
      .watch()
      .asyncMap((_) => find(id));
  @override
  Future<void> save(SupplierOrderLayoutProjection p) => atomic(() async {
    await db
        .into(db.supplierOrderLayouts)
        .insertOnConflictUpdate(
          SupplierOrderLayoutsCompanion.insert(
            id: p.id,
            supplierId: p.id,
            active: Value(p.active),
            version: Value(p.version),
            createdEventId: Value(p.createdEventId),
            lastEventId: Value(p.lastEventId),
            lastServerSequence: Value(p.lastServerSequence),
          ),
        );
    await (db.delete(
      db.supplierOrderLayoutItems,
    )..where((t) => t.layoutId.equals(p.id))).go();
    await db.batch(
      (b) => b.insertAll(db.supplierOrderLayoutItems, [
        for (var i = 0; i < p.variantIds.length; i++)
          SupplierOrderLayoutItemsCompanion.insert(
            layoutId: p.id,
            variantId: p.variantIds[i],
            position: i,
          ),
      ]),
    );
  });
  @override
  Future<void> delete(String id) => atomic(() async {
    await (db.delete(
      db.supplierOrderLayoutItems,
    )..where((t) => t.layoutId.equals(id))).go();
    await (db.delete(
      db.supplierOrderLayouts,
    )..where((t) => t.id.equals(id))).go();
  });
  @override
  Future<void> acknowledge(String id, int sequence) async {
    await (db.update(db.supplierOrderLayouts)..where(
          (t) =>
              t.id.equals(id) &
              (t.lastServerSequence.isNull() |
                  t.lastServerSequence.isSmallerThanValue(sequence)),
        ))
        .write(
          SupplierOrderLayoutsCompanion(lastServerSequence: Value(sequence)),
        );
  }

  @override
  Future<List<String>> catalogDependencies(
    String supplierId,
    List<String> variants,
    List<String> before,
  ) async {
    final supplier = await (db.select(
      db.suppliers,
    )..where((t) => t.id.equals(supplierId))).getSingleOrNull();
    if (supplier == null || !supplier.active || supplier.lastEventId == null) {
      throw StateError('El proveedor no está disponible.');
    }
    final deps = <String>{supplier.lastEventId!};
    for (final id in variants) {
      final rows = await db
          .customSelect(
            'SELECT p.last_event_id, v.active, p.active product_active, EXISTS(SELECT 1 FROM variant_suppliers vs WHERE vs.variant_id=v.id AND vs.supplier_id=?) associated FROM product_variants v JOIN products p ON p.id=v.product_id WHERE v.id=?',
            variables: [Variable(supplierId), Variable(id)],
          )
          .get();
      if (rows.isEmpty ||
          (!before.contains(id) &&
              (rows.single.read<int>('active') != 1 ||
                  rows.single.read<int>('product_active') != 1 ||
                  rows.single.read<int>('associated') != 1))) {
        throw StateError('La variante ya no está asociada al proveedor.');
      }
      final eventId = rows.single.readNullable<String>('last_event_id');
      if (eventId == null) {
        throw StateError('La variante no tiene historial acreditado.');
      }
      deps.add(eventId);
    }
    return deps.toList()..sort();
  }

  @override
  Future<void> restore(SyncEvent event) => atomic(() async {
    final current = await find(event.aggregateId);
    if (current?.lastEventId != event.eventId) return;
    final p = SupplierOrderLayoutSavedPayload.fromJson(event.payload);
    if (p.baseEventId == null) {
      await delete(event.aggregateId);
      return;
    }
    final baseEvent = await (db.select(
      db.events,
    )..where((e) => e.eventId.equals(p.baseEventId!))).getSingleOrNull();
    await save(
      SupplierOrderLayoutProjection(
        id: current!.id,
        variantIds: p.before,
        version: event.baseVersion!,
        createdEventId: current.createdEventId,
        lastEventId: p.baseEventId,
        lastServerSequence:
            baseEvent?.serverSequence ??
            event.baseServerSequence ??
            current.lastServerSequence,
      ),
    );
  });
}
