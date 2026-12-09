import 'projections/customer_loyalty_store.dart';
import 'payloads/customer_card_assigned_payload.dart';
import 'payloads/customer_card_batch_issued_payload.dart';
import 'payloads/loyalty_program_saved_payload.dart';
import 'projections/customer_card_store.dart';
import 'projections/supplier_order_layout_store.dart';
import 'payloads/supplier_order_layout_saved_payload.dart';
import 'inventory_deletion_conflict_restorer.dart';
import 'payloads/recurso_inventario_eliminado_payload.dart';
import 'projections/supplier_order_projection_store.dart';
import 'supplier_order_operation.dart';
import 'sale_adjustment_sync_contract.dart';
import 'proveedor_conflict_projection_restorer.dart';
import 'payloads/proveedor_creado_payload.dart';
import 'payloads/proveedor_actualizado_payload.dart';
import 'projections/proveedor_projection_store.dart';
import 'payloads/caja_abierta_payload.dart';
import 'payloads/caja_compartida_actualizada_payload.dart';
import 'payloads/caja_cerrada_payload.dart';
import 'payloads/cliente_creado_payload.dart';
import 'payloads/cliente_actualizado_payload.dart';
import 'cliente_conflict_projection_restorer.dart';
import 'projections/cliente_projection_store.dart';
import 'categoria_conflict_projection_restorer.dart';
import 'categoria_eliminada_conflict_projection_restorer.dart';
import 'categoria_movida_conflict_projection_restorer.dart';
import 'models/sync_event.dart';
import 'payloads/categoria_actualizada_payload.dart';
import 'payloads/categoria_creada_payload.dart';
import 'payloads/categoria_eliminada_payload.dart';
import 'payloads/categoria_movida_payload.dart';
import 'payloads/espacio_creado_payload.dart';
import 'payloads/producto_creado_payload.dart';
import 'payloads/producto_actualizado_payload.dart';
import 'payloads/movimiento_financiero_registrado_payload.dart';
import 'payloads/movimiento_inventario_registrado_payload.dart';
import 'payloads/recurso_inventario_actualizado_payload.dart';
import 'payloads/recurso_inventario_creado_payload.dart';
import 'payloads/categoria_financiera_creada_payload.dart';
import 'projections/categoria_projection_store.dart';
import 'projections/espacio_projection_store.dart';
import 'projections/producto_projection_store.dart';
import 'projections/inventory_projection_store.dart';

class SyncConflictProjectionCleaner {
  SyncConflictProjectionCleaner({
    this.supplierOrderLayoutStore,
    this.customerCardStore,
    this.customerLoyaltyStore,
    this.supplierOrderStore,
    this.clienteProjectionStore,
    this.proveedorProjectionStore,
    required EspacioProjectionStore espacioProjectionStore,
    required CategoriaProjectionStore categoriaProjectionStore,
    ProductoProjectionStore? productoProjectionStore,
    InventoryProjectionStore? inventoryProjectionStore,
    required CategoriaConflictProjectionRestorer
    categoriaConflictProjectionRestorer,
    required CategoriaMovidaConflictProjectionRestorer
    categoriaMovidaConflictProjectionRestorer,
    CategoriaEliminadaConflictProjectionRestorer?
    categoriaEliminadaConflictProjectionRestorer,
  }) : _espacioProjectionStore = espacioProjectionStore,
       _categoriaProjectionStore = categoriaProjectionStore,
       _productoProjectionStore = productoProjectionStore,
       _inventoryProjectionStore = inventoryProjectionStore,
       _categoriaConflictProjectionRestorer =
           categoriaConflictProjectionRestorer,
       _categoriaMovidaConflictProjectionRestorer =
           categoriaMovidaConflictProjectionRestorer,
       _categoriaEliminadaConflictProjectionRestorer =
           categoriaEliminadaConflictProjectionRestorer;

  final SupplierOrderLayoutStore? supplierOrderLayoutStore;
  final CustomerCardStore? customerCardStore;
  final CustomerLoyaltyStore? customerLoyaltyStore;
  final SupplierOrderProjectionStore? supplierOrderStore;
  final ClienteProjectionStore? clienteProjectionStore;
  final ProveedorProjectionStore? proveedorProjectionStore;
  final EspacioProjectionStore _espacioProjectionStore;
  final CategoriaProjectionStore _categoriaProjectionStore;
  final ProductoProjectionStore? _productoProjectionStore;
  final InventoryProjectionStore? _inventoryProjectionStore;
  final CategoriaConflictProjectionRestorer
  _categoriaConflictProjectionRestorer;
  final CategoriaMovidaConflictProjectionRestorer
  _categoriaMovidaConflictProjectionRestorer;
  final CategoriaEliminadaConflictProjectionRestorer?
  _categoriaEliminadaConflictProjectionRestorer;

  Future<void> hideConflictProjection(SyncEvent event) async {
    if (event.eventType == CustomerCardAssignedPayload.eventType) {
      await customerLoyaltyStore?.restore(event);
      return;
    }
    if (event.eventType == LoyaltyProgramSavedPayload.eventType ||
        event.eventType == CustomerCardBatchIssuedPayload.eventType) {
      await customerCardStore?.restore(event);
      return;
    }
    if (SupplierOrderOperation.eventTypes.contains(event.eventType)) {
      await supplierOrderStore?.restore(event);
      return;
    }
    if (event.eventType == SupplierOrderLayoutSavedPayload.eventType) {
      await supplierOrderLayoutStore?.restore(event);
      return;
    }
    if (SaleAdjustmentSyncContract.supports(event.eventType)) {
      return; // Evidencia física inmutable.
    }
    if (event.eventType == ProveedorActualizadoPayload.eventType) {
      final store = proveedorProjectionStore;
      if (store != null) {
        await ProveedorConflictProjectionRestorer(store).restore(event);
      }
      return;
    }
    if (event.eventType == ProveedorCreadoPayload.eventType) {
      await proveedorProjectionStore?.deleteCreatedByEvent(event.eventId);
      return;
    }
    if (event.eventType == CajaCompartidaActualizadaPayload.eventType ||
        event.eventType == CajaAbiertaPayload.eventType ||
        event.eventType == CajaCerradaPayload.eventType) {
      return; // Estado operativo y hechos conservados.
    }
    if (event.eventType == ClienteActualizadoPayload.eventType) {
      final store = clienteProjectionStore;
      if (store != null) {
        await ClienteConflictProjectionRestorer(store).restore(event);
      }
    } else if (event.eventType == ClienteCreadoPayload.eventType) {
      await clienteProjectionStore?.deleteCreatedByEvent(event.eventId);
    } else if (event.eventType == EspacioCreadoPayload.eventType) {
      await _espacioProjectionStore.deleteCreatedByEvent(event.eventId);
    } else if (event.eventType == CategoriaCreadaPayload.eventType) {
      await _categoriaProjectionStore.deleteCreatedByEvent(event.eventId);
    } else if (event.eventType == CategoriaActualizadaPayload.eventType) {
      await _categoriaConflictProjectionRestorer.restore(event);
    } else if (event.eventType == CategoriaMovidaPayload.eventType) {
      await _categoriaMovidaConflictProjectionRestorer.restore(event);
    } else if (event.eventType == CategoriaEliminadaPayload.eventType) {
      await _categoriaEliminadaConflictProjectionRestorer?.restore(event);
    } else if (event.eventType == ProductoActualizadoPayload.eventType) {
      final payload = ProductoActualizadoPayload.fromJson(event.payload);
      await _productoProjectionStore?.applyUpdate(
        event,
        payload.before,
        restore: true,
        baseEventId: payload.baseEventId,
      );
    } else if (event.eventType == ProductoCreadoPayload.eventType) {
      await _productoProjectionStore?.deleteCreatedByEvent(event.eventId);
    } else if (event.eventType == RecursoInventarioEliminadoPayload.eventType) {
      await restoreInventoryDeletion(_inventoryProjectionStore, event);
    } else if (event.eventType == RecursoInventarioCreadoPayload.eventType) {
      await _inventoryProjectionStore?.deleteCreatedByEvent(event.eventId);
    } else if (event.eventType ==
        RecursoInventarioActualizadoPayload.eventType) {
      final payload = RecursoInventarioActualizadoPayload.fromJson(
        event.payload,
      );
      await _inventoryProjectionStore?.restoreItemUpdate(
        inventoryItemId: event.aggregateId,
        eventId: event.eventId,
        baseEventId: payload.baseEventId,
        baseVersion: event.baseVersion!,
        baseServerSequence: event.baseServerSequence,
        previousName: payload.previousName,
        nextName: payload.nextName,
      );
    } else if (event.eventType ==
        MovimientoInventarioRegistradoPayload.eventType) {
      final payload = MovimientoInventarioRegistradoPayload.fromJson(
        event.payload,
      );
      await _inventoryProjectionStore?.restoreMovement(
        inventoryItemId: event.aggregateId,
        eventId: event.eventId,
        baseEventId: payload.baseEventId,
        baseVersion: event.baseVersion!,
        baseServerSequence: event.baseServerSequence,
        movementId: payload.movement.movementId,
        quantityDeltaAtomic: payload.movement.quantityDeltaAtomic,
      );
    } else if (event.eventType == CategoriaFinancieraCreadaPayload.eventType) {
      // No-op explícito: un conflicto/incidencia de entrega de una categoría
      // financiera nunca la borra ni la revierte. Sus registros la referencian
      // vía FK RESTRICT y el hecho financiero permanece visible (§6.5, §6.7).
    } else if (event.eventType ==
        MovimientoFinancieroRegistradoPayload.eventType) {
      // No-op explícito: el registro (dinero ya aplicado) permanece y la
      // incidencia se conserva como motivo del evento.
    }
  }
}
