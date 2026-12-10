import '../../../domain/customer_cards/customer_card_assignment.dart';
import '../../../domain/customer_cards/loyalty_balance.dart';
import '../models/sync_event.dart';
import '../payloads/customer_card_assigned_payload.dart';
import '../payloads/loyalty_points_redeemed_payload.dart';
import '../payloads/cliente_venta_borrador_seleccionado_payload.dart';

abstract interface class CustomerLoyaltyStore {
  Future<T> atomic<T>(Future<T> Function() action);
  Future<CustomerCardAssignment?> card(String code);
  Future<void> assign(SyncEvent event, CustomerCardAssignedPayload payload);
  Future<SyncEvent?> redemptionEvent(String eventId);
  Future<List<String>> redemptionDependencies(String clienteId);
  Future<void> redeem(SyncEvent event, LoyaltyPointsRedeemedPayload payload);
  Future<void> restore(SyncEvent event);
  Future<void> acknowledge(SyncEvent event, int sequence);
  Future<ClienteVentaBorradorSeleccionadoPayload?> selection(String saleId);
  Future<void> rebuild();
  Stream<LoyaltyBalance> watchBalance(String clienteId);
  Stream<List<Map<String, Object?>>> watchMovements(String clienteId);
}
