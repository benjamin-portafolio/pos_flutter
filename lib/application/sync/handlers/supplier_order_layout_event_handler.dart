import '../models/sync_event.dart';
import '../payloads/supplier_order_layout_saved_payload.dart';
import '../projections/supplier_order_layout_projection.dart';
import '../projections/supplier_order_layout_store.dart';

class SupplierOrderLayoutEventHandler {
  SupplierOrderLayoutEventHandler(this.store);
  final SupplierOrderLayoutStore store;
  Future<void> apply(SyncEvent event) => store.atomic(() async {
    final p = SupplierOrderLayoutSavedPayload.fromJson(event.payload);
    if (event.eventType != SupplierOrderLayoutSavedPayload.eventType ||
        event.aggregateType != SupplierOrderLayoutSavedPayload.aggregateType ||
        event.aggregateId != p.supplierId ||
        event.baseVersion == null ||
        event.baseVersion! < 1) {
      throw const FormatException('Identidad o versión del orden inválida.');
    }
    final current = await store.find(event.aggregateId);
    if (current?.lastEventId == event.eventId) return;
    if (p.baseEventId == null
        ? current != null ||
              event.baseVersion != 1 ||
              event.baseServerSequence != null
        : current == null ||
              !current.active ||
              current.lastEventId != p.baseEventId ||
              current.version != event.baseVersion ||
              (event.baseServerSequence != null &&
                  current.lastServerSequence != event.baseServerSequence) ||
              !SupplierOrderLayoutSavedPayload.same(
                current.variantIds,
                p.before,
              )) {
      throw StateError(
        'El orden del proveedor cambió. Vuelve a abrir la configuración.',
      );
    }
    await store.catalogDependencies(p.supplierId, p.after, p.before);
    await store.save(
      SupplierOrderLayoutProjection(
        id: p.supplierId,
        variantIds: p.after,
        version: current == null ? 1 : current.version + 1,
        createdEventId: current?.createdEventId ?? event.eventId,
        lastEventId: event.eventId,
        lastServerSequence: event.serverSequence ?? current?.lastServerSequence,
      ),
    );
  });
}
