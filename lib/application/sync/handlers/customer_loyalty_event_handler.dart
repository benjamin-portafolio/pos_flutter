import '../payloads/inventory_movement_payload.dart';
import '../../../domain/ventas/sale_status.dart';
import '../models/sync_event.dart';
import '../payloads/customer_card_assigned_payload.dart';
import '../payloads/loyalty_points_redeemed_payload.dart';
import '../payloads/cliente_venta_borrador_seleccionado_payload.dart';
import '../projections/customer_loyalty_store.dart';
import '../projections/sale_draft_projection_store.dart';
import '../projections/sale_projection.dart';

class CustomerLoyaltyEventHandler {
  CustomerLoyaltyEventHandler(this.store, this.drafts);
  final CustomerLoyaltyStore store;
  final SaleDraftProjectionStore drafts;
  Future<void> apply(SyncEvent e) async {
    if (e.eventType == LoyaltyPointsRedeemedPayload.eventType) {
      await store.redeem(e, LoyaltyPointsRedeemedPayload.fromJson(e.payload));
      return;
    }
    if (e.eventType == CustomerCardAssignedPayload.eventType) {
      await store.assign(e, CustomerCardAssignedPayload.fromJson(e.payload));
      return;
    }
    await drafts.atomic(() async {
      InventoryMovementPayload.requiredUuidV4(e.aggregateId, 'sale_id');
      final p = ClienteVentaBorradorSeleccionadoPayload.fromJson(e.payload);
      if (e.eventType != ClienteVentaBorradorSeleccionadoPayload.eventType ||
          e.aggregateType !=
              ClienteVentaBorradorSeleccionadoPayload.aggregateType ||
          e.serverSequence != null ||
          e.deliveryStatus != 'not_required') {
        throw const FormatException('La selección del borrador es local.');
      }
      if (await drafts.wasCleared(e.aggregateId)) return;
      final sale = await drafts.findById(e.aggregateId);
      if (sale?.lastEventId == e.eventId) return;
      if ((sale?.version ?? 0) != e.baseVersion ||
          (sale != null &&
              (!sale.active ||
                  sale.status != SaleStatus.borrador ||
                  sale.userId != e.userId ||
                  sale.deviceId != e.deviceId))) {
        throw StateError('El borrador cambió.');
      }
      await drafts.saveSale(
        SaleProjection(
          id: e.aggregateId,
          active: true,
          version: (e.baseVersion ?? 0) + 1,
          createdEventId: sale?.createdEventId ?? e.eventId,
          lastEventId: e.eventId,
          lastServerSequence: null,
          pricingContractVersion: sale?.pricingContractVersion ?? 2,
          pricingMode: sale?.pricingMode ?? 'normal',
          clienteId: p.clienteId,
          userId: e.userId,
          deviceId: e.deviceId,
          status: SaleStatus.borrador,
          totalMinor: sale?.totalMinor ?? 0,
          createdAtLocal: sale?.createdAtLocal ?? e.createdAtLocal,
          updatedAtLocal: e.createdAtLocal,
        ),
      );
    });
  }
}
