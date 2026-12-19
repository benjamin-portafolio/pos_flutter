import '../../../domain/ventas/sale_status.dart';
import '../applied_local_event_reader.dart';
import '../local_pricing_event_identity.dart';
import '../models/sync_event.dart';
import '../payloads/precio_linea_venta_borrador_cambiado_payload.dart';
import '../payloads/sale_item_snapshot.dart';
import '../projections/sale_draft_projection_store.dart';
import '../projections/sale_item_projection.dart';
import '../projections/sale_projection.dart';

class PrecioLineaVentaBorradorCambiadoEventHandler {
  PrecioLineaVentaBorradorCambiadoEventHandler(this.store);
  final SaleDraftProjectionStore store;

  Future<void> apply(SyncEvent event) => store.atomic(() async {
    final p = PrecioLineaVentaBorradorCambiadoPayload.fromJson(event.payload);
    p.validateEvent(event);
    final applied = await (store as AppliedLocalEventReader).appliedLocalEvent(
      event.eventId,
    );
    if (applied != null) {
      if (!LocalPricingEventIdentity.same(applied, event)) {
        throw StateError('Identidad de operación reutilizada.');
      }
      return;
    }
    final sale = await store.findById(event.aggregateId);
    if (sale == null ||
        await store.wasCleared(event.aggregateId) ||
        !sale.active ||
        sale.status != SaleStatus.borrador ||
        sale.userId != event.userId ||
        sale.deviceId != event.deviceId ||
        sale.version != event.baseVersion ||
        sale.lastEventId != p.expectedDraftEventId ||
        sale.totalMinor != p.previousTotalMinor ||
        sale.pricingContractVersion != p.previousPricingContractVersion ||
        sale.pricingMode != p.pricingMode) {
      throw StateError('stale_base: cambió el borrador.');
    }
    final lines = (await store.items(sale.id)).where((l) => l.active).toList();
    final target = lines
        .where((l) => l.id == p.saleItemId && l.saleId == sale.id)
        .firstOrNull;
    var sum = BigInt.zero;
    for (final line in lines) {
      if (line.persistedTotalMinor != null &&
          line.persistedTotalMinor != line.snapshot.totalMinor) {
        throw StateError('Importe de partida incoherente.');
      }
      sum += BigInt.from(line.snapshot.totalMinor);
    }
    if (target == null ||
        sum != BigInt.from(sale.totalMinor) ||
        !LocalPricingEventIdentity.jsonEqual(
          target.snapshot.toCapturedJson(),
          p.before.toCapturedJson(),
        )) {
      throw StateError('stale_base: cambió la partida.');
    }
    if (target.version < 1 || target.version >= SaleItemSnapshot.maxInteger) {
      throw const FormatException('Revisión de partida fuera de rango.');
    }
    // El trigger exige cabecera3 ANTES de la primera línea3 en esta transacción.
    await store.saveSale(
      SaleProjection(
        id: sale.id,
        active: sale.active,
        version: sale.version + 1,
        createdEventId: sale.createdEventId,
        lastEventId: event.eventId,
        lastServerSequence: sale.lastServerSequence,
        userId: sale.userId,
        deviceId: sale.deviceId,
        status: sale.status,
        totalMinor: p.totalMinor,
        pricingContractVersion: 3,
        pricingMode: sale.pricingMode,
        clienteId: sale.clienteId,
        createdAtLocal: sale.createdAtLocal,
        updatedAtLocal: event.createdAtLocal,
      ),
    );
    await store.saveItem(
      SaleItemProjection(
        id: target.id,
        active: target.active,
        version: target.version + 1,
        createdEventId: target.createdEventId,
        lastEventId: event.eventId,
        lastServerSequence: target.lastServerSequence,
        saleId: target.saleId,
        sortOrder: target.sortOrder,
        snapshot: p.after,
      ),
    );
  });
}
