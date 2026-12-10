import 'payloads/loyalty_points_redeemed_payload.dart';
import 'payloads/loyalty_program_saved_payload.dart';
import 'payloads/customer_card_assigned_payload.dart';
import 'models/sync_event.dart';
import 'payloads/abono_cliente_registrado_payload.dart';
import 'payloads/caja_abierta_payload.dart';
import 'payloads/caja_cerrada_payload.dart';
import 'payloads/caja_compartida_actualizada_payload.dart';
import 'payloads/categoria_actualizada_payload.dart';
import 'payloads/categoria_eliminada_payload.dart';
import 'payloads/categoria_movida_payload.dart';
import 'payloads/cliente_actualizado_payload.dart';
import 'payloads/movimiento_financiero_registrado_payload.dart';
import 'payloads/movimiento_inventario_registrado_payload.dart';
import 'payloads/producto_actualizado_payload.dart';
import 'payloads/producto_creado_payload.dart';
import 'payloads/proveedor_actualizado_payload.dart';
import 'payloads/recurso_inventario_actualizado_payload.dart';
import 'payloads/recurso_inventario_eliminado_payload.dart';
import 'payloads/supplier_order_layout_saved_payload.dart';
import 'payloads/venta_confirmada_payload.dart';
import 'sale_adjustment_sync_contract.dart';
import 'supplier_order_operation.dart';

/// Antecedentes declarados por los contratos; compartidos por envío y consulta.
/// Las referencias de recursos de pedidos se comprueban además por event_refs.
class SyncEventDependencies {
  static Set<String> of(SyncEvent event) {
    if (event.eventType == LoyaltyPointsRedeemedPayload.eventType) {
      return LoyaltyPointsRedeemedPayload.fromJson(event.payload).dependencies;
    }
    if (SupplierOrderOperation.eventTypes.contains(event.eventType)) {
      return {?SupplierOrderOperation.decode(event).baseEventId};
    }
    if (SaleAdjustmentSyncContract.supports(event.eventType)) {
      return SaleAdjustmentSyncContract.dependencies(event).toSet();
    }
    if (event.eventType == LoyaltyProgramSavedPayload.eventType) {
      return {?LoyaltyProgramSavedPayload.fromJson(event.payload).baseEventId};
    }
    if (event.eventType == CustomerCardAssignedPayload.eventType) {
      return CustomerCardAssignedPayload.fromJson(
        event.payload,
      ).dependencies.toSet();
    }
    switch (event.eventType) {
      case CajaCompartidaActualizadaPayload.eventType:
        return CajaCompartidaActualizadaPayload.fromJson(
          event.payload,
        ).dependencyEventIds.toSet();
      case CajaAbiertaPayload.eventType:
        return CajaAbiertaPayload.fromJson(
          event.payload,
        ).dependencyEventIds.toSet();
      case CajaCerradaPayload.eventType:
        return CajaCerradaPayload.fromJson(
          event.payload,
        ).dependencyEventIds.toSet();
      case SupplierOrderLayoutSavedPayload.eventType:
        final p = SupplierOrderLayoutSavedPayload.fromJson(event.payload);
        return {...p.dependencyEventIds, ?p.baseEventId};
      case ProveedorActualizadoPayload.eventType:
        return {
          ProveedorActualizadoPayload.fromJson(event.payload).baseEventId,
        };
      case ClienteActualizadoPayload.eventType:
        return {ClienteActualizadoPayload.fromJson(event.payload).baseEventId};
      case AbonoClienteRegistradoPayload.eventType:
        return AbonoClienteRegistradoPayload.fromJson(
          event.payload,
        ).dependencyEventIds.toSet();
      case VentaConfirmadaPayload.eventType:
        return VentaConfirmadaPayload.fromJson(
          event.payload,
        ).dependencyEventIds.toSet();
      case CategoriaActualizadaPayload.eventType:
        return {
          CategoriaActualizadaPayload.fromJson(event.payload).baseEventId,
        };
      case CategoriaMovidaPayload.eventType:
        final p = CategoriaMovidaPayload.fromJson(event.payload);
        return {p.baseEventId, p.categoriaDesplazadaBaseEventId};
      case CategoriaEliminadaPayload.eventType:
        final p = CategoriaEliminadaPayload.fromJson(event.payload);
        return {
          p.baseEventId,
          ...p.categoriasDesplazadas.map((c) => c.baseEventId),
        };
      case ProductoActualizadoPayload.eventType:
        return ProductoActualizadoPayload.fromJson(
          event.payload,
        ).dependencyEventIds.toSet();
      case ProductoCreadoPayload.eventType:
        final p = ProductoCreadoPayload.fromJson(event.payload);
        return {
          ?p.dependenciaCategoria?.dependsOnEventId,
          for (final d in p.dependenciasProveedores) ?d.dependsOnEventId,
          for (final d in p.dependenciasInventario) ?d.dependsOnEventId,
        };
      case RecursoInventarioEliminadoPayload.eventType:
        return {
          RecursoInventarioEliminadoPayload.fromJson(event.payload).baseEventId,
        };
      case RecursoInventarioActualizadoPayload.eventType:
        return {
          RecursoInventarioActualizadoPayload.fromJson(
            event.payload,
          ).baseEventId,
        };
      case MovimientoInventarioRegistradoPayload.eventType:
        return {
          MovimientoInventarioRegistradoPayload.fromJson(
            event.payload,
          ).baseEventId,
        };
      case MovimientoFinancieroRegistradoPayload.eventType:
        return MovimientoFinancieroRegistradoPayload.fromJson(
          event.payload,
        ).dependencyEventIds.toSet();
      default:
        return const {};
    }
  }
}
