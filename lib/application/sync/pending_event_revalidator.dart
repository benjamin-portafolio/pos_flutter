import 'revalidation/loyalty_program_pending_validator.dart';
import 'revalidation/loyalty_redemption_pending_validator.dart';
import 'payloads/loyalty_points_redeemed_payload.dart';
import 'projections/customer_card_store.dart';
import 'payloads/loyalty_program_saved_payload.dart';
import 'revalidation/supplier_order_layout_pending_validator.dart';
import 'projections/supplier_order_layout_store.dart';
import 'payloads/supplier_order_layout_saved_payload.dart';
import 'projections/supplier_order_projection_store.dart';
import 'supplier_order_operation.dart';
import 'revalidation/supplier_order_pending_validator.dart';
import 'projections/variant_inventory_tracking_store.dart';
import 'payloads/recurso_inventario_eliminado_payload.dart';
import 'payloads/operacion_venta_conciliada_payload.dart';
import 'payloads/venta_anulada_payload.dart';
import 'payloads/devolucion_venta_registrada_payload.dart';
import 'revalidation/sale_adjustment_pending_event_validator.dart';
import 'revalidation/proveedor_pending_event_validator.dart';
import 'payloads/proveedor_creado_payload.dart';
import 'payloads/proveedor_actualizado_payload.dart';
import 'projections/proveedor_projection_store.dart';
import 'revalidation/cash_pending_event_validator.dart';
import 'revalidation/account_balance_pending_event_validator.dart';
import 'payloads/caja_abierta_payload.dart';
import 'payloads/caja_compartida_actualizada_payload.dart';
import 'payloads/caja_cerrada_payload.dart';
import 'projections/cash_projection_store.dart';
import 'projections/account_balance_baseline_projection_store.dart';
import 'payloads/abono_cliente_registrado_payload.dart';
import 'payloads/cliente_creado_payload.dart';
import 'payloads/cliente_actualizado_payload.dart';
import 'projections/cliente_projection_store.dart';
import 'revalidation/cliente_pending_event_validator.dart';
import 'payloads/venta_confirmada_payload.dart';
import 'revalidation/sale_pending_event_validator.dart';
import 'categoria_conflict_projection_restorer.dart';
import 'categoria_eliminada_conflict_projection_restorer.dart';
import 'categoria_movida_conflict_projection_restorer.dart';
import 'models/pending_revalidation_report.dart';
import 'models/sync_event.dart';
import 'payloads/categoria_actualizada_payload.dart';
import 'payloads/categoria_creada_payload.dart';
import 'payloads/categoria_eliminada_payload.dart';
import 'payloads/categoria_movida_payload.dart';
import 'payloads/espacio_creado_payload.dart';
import 'payloads/movimiento_inventario_registrado_payload.dart';
import 'payloads/producto_actualizado_payload.dart';
import 'payloads/producto_creado_payload.dart';
import 'payloads/categoria_financiera_creada_payload.dart';
import 'payloads/movimiento_financiero_registrado_payload.dart';
import 'payloads/saldo_cuenta_inicial_declarado_payload.dart';
import 'payloads/recurso_inventario_actualizado_payload.dart';
import 'payloads/recurso_inventario_creado_payload.dart';
import 'projections/categoria_projection_store.dart';
import 'projections/espacio_projection_store.dart';
import 'projections/financial_category_projection_store.dart';
import 'projections/inventory_projection_store.dart';
import 'projections/producto_projection_store.dart';
import 'revalidation/categoria_pending_event_validator.dart';
import 'revalidation/espacio_pending_event_validator.dart';
import 'revalidation/financial_pending_event_validator.dart';
import 'revalidation/inventory_pending_event_validator.dart';
import 'revalidation/pending_conflict.dart';
import 'revalidation/pending_event_dependency_resolver.dart';
import 'revalidation/pending_event_validator.dart';
import 'revalidation/producto_pending_event_validator.dart';
import 'sync_persistence.dart';
import 'synced_event_history.dart';

class PendingEventRevalidator {
  PendingEventRevalidator({
    CashProjectionStore? cashProjectionStore,
    AccountBalanceBaselineProjectionStore?
    accountBalanceBaselineProjectionStore,
    SupplierOrderLayoutStore? supplierOrderLayoutStore,
    CustomerCardStore? customerCardStore,
    SupplierOrderProjectionStore? supplierOrderStore,
    ClienteProjectionStore? clienteProjectionStore,
    ProveedorProjectionStore? proveedorProjectionStore,
    required SyncPersistence syncPersistence,
    required SyncedEventHistory syncedEventHistory,
    required EspacioProjectionStore espacioProjectionStore,
    required CategoriaProjectionStore categoriaProjectionStore,
    ProductoProjectionStore? productoProjectionStore,
    InventoryProjectionStore? inventoryProjectionStore,
    VariantInventoryTrackingStore? inventoryTrackingStore,
    FinancialCategoryProjectionStore? financialCategoryProjectionStore,
    required CategoriaConflictProjectionRestorer
    categoriaConflictProjectionRestorer,
    required CategoriaMovidaConflictProjectionRestorer
    categoriaMovidaConflictProjectionRestorer,
    CategoriaEliminadaConflictProjectionRestorer?
    categoriaEliminadaConflictProjectionRestorer,
  }) : _syncPersistence = syncPersistence {
    final dependencies = PendingEventDependencyResolver(syncedEventHistory);
    final space = EspacioPendingEventValidator(
      espacioProjectionStore: espacioProjectionStore,
    );
    final category = CategoriaPendingEventValidator(
      categoriaProjectionStore: categoriaProjectionStore,
      productoProjectionStore: productoProjectionStore,
      syncedEventHistory: syncedEventHistory,
      dependencies: dependencies,
      categoriaConflictProjectionRestorer: categoriaConflictProjectionRestorer,
      categoriaMovidaConflictProjectionRestorer:
          categoriaMovidaConflictProjectionRestorer,
      categoriaEliminadaConflictProjectionRestorer:
          categoriaEliminadaConflictProjectionRestorer,
    );
    final product = ProductoPendingEventValidator(
      proveedorProjectionStore: proveedorProjectionStore,
      productoProjectionStore: productoProjectionStore,
      categoriaProjectionStore: categoriaProjectionStore,
      inventoryProjectionStore: inventoryProjectionStore,
      syncPersistence: syncPersistence,
      syncedEventHistory: syncedEventHistory,
      dependencies: dependencies,
    );
    final inventory = InventoryPendingEventValidator(
      trackingStore: inventoryTrackingStore,
      inventoryProjectionStore: inventoryProjectionStore,
      syncedEventHistory: syncedEventHistory,
      dependencies: dependencies,
    );
    final financial = FinancialPendingEventValidator(
      financialCategoryProjectionStore: financialCategoryProjectionStore,
      syncedEventHistory: syncedEventHistory,
    );
    final cash = CashPendingEventValidator(
      syncedEventHistory,
      cashProjectionStore,
    );
    _validators = {
      LoyaltyPointsRedeemedPayload.eventType: LoyaltyRedemptionPendingValidator(
        syncedEventHistory,
      ),
      if (customerCardStore != null)
        LoyaltyProgramSavedPayload.eventType: LoyaltyProgramPendingValidator(
          customerCardStore,
          syncedEventHistory,
        ),
      if (supplierOrderLayoutStore != null)
        SupplierOrderLayoutSavedPayload.eventType:
            SupplierOrderLayoutPendingValidator(
              supplierOrderLayoutStore,
              syncedEventHistory,
            ),
      OperacionVentaConciliadaPayload.eventType:
          SaleAdjustmentPendingEventValidator(syncedEventHistory),
      VentaAnuladaPayload.eventType: SaleAdjustmentPendingEventValidator(
        syncedEventHistory,
      ),
      DevolucionVentaRegistradaPayload.eventType:
          SaleAdjustmentPendingEventValidator(syncedEventHistory),
      if (proveedorProjectionStore != null)
        ProveedorCreadoPayload.eventType: ProveedorPendingEventValidator(
          proveedorProjectionStore,
          syncedEventHistory,
        ),
      if (proveedorProjectionStore != null)
        ProveedorActualizadoPayload.eventType: ProveedorPendingEventValidator(
          proveedorProjectionStore,
          syncedEventHistory,
        ),
      CajaCompartidaActualizadaPayload.eventType: cash,
      CajaAbiertaPayload.eventType: cash,
      CajaCerradaPayload.eventType: cash,
      if (accountBalanceBaselineProjectionStore != null)
        SaldoCuentaInicialDeclaradoPayload.eventType:
            AccountBalancePendingEventValidator(
              accountBalanceBaselineProjectionStore,
            ),
      if (supplierOrderStore != null)
        for (final type in SupplierOrderOperation.eventTypes)
          type: SupplierOrderPendingValidator(
            supplierOrderStore,
            syncedEventHistory,
          ),
      AbonoClienteRegistradoPayload.eventType: SalePendingEventValidator(
        syncedEventHistory,
      ),
      if (clienteProjectionStore != null)
        ClienteCreadoPayload.eventType: ClientePendingEventValidator(
          clienteProjectionStore,
          syncedEventHistory,
        ),
      if (clienteProjectionStore != null)
        ClienteActualizadoPayload.eventType: ClientePendingEventValidator(
          clienteProjectionStore,
          syncedEventHistory,
        ),
      VentaConfirmadaPayload.eventType: SalePendingEventValidator(
        syncedEventHistory,
      ),
      EspacioCreadoPayload.eventType: space,
      CategoriaCreadaPayload.eventType: category,
      CategoriaActualizadaPayload.eventType: category,
      CategoriaMovidaPayload.eventType: category,
      CategoriaEliminadaPayload.eventType: category,
      ProductoActualizadoPayload.eventType: product,
      ProductoCreadoPayload.eventType: product,
      RecursoInventarioCreadoPayload.eventType: inventory,
      RecursoInventarioActualizadoPayload.eventType: inventory,
      RecursoInventarioEliminadoPayload.eventType: inventory,
      MovimientoInventarioRegistradoPayload.eventType: inventory,
      if (financialCategoryProjectionStore != null)
        CategoriaFinancieraCreadaPayload.eventType: financial,
      if (financialCategoryProjectionStore != null)
        MovimientoFinancieroRegistradoPayload.eventType: financial,
    };
  }

  final SyncPersistence _syncPersistence;
  late final Map<String, PendingEventValidator> _validators;

  Future<PendingRevalidationReport> revalidatePendingEvents() async {
    final events = await _syncPersistence.pendingEvents();
    final detected = <({SyncEvent event, PendingConflict conflict})>[];
    final conflictedEventIds = <String>{};

    for (final event in events) {
      final validator = _validators[event.eventType];
      if (validator == null) continue;
      final conflict = await validator.validate(event, conflictedEventIds);

      if (conflict == null) continue;

      detected.add((event: event, conflict: conflict));
      conflictedEventIds.add(event.eventId);
    }

    await _syncPersistence.runInTransaction(() async {
      for (final entry in detected) {
        await _syncPersistence.updateEventSyncStatus(
          entry.event.eventId,
          'conflict',
          rejectionReason: entry.conflict.reason,
        );
      }
      for (final entry in detected.reversed) {
        await _validators[entry.event.eventType]!.restore(
          entry.event,
          entry.conflict,
        );
      }
    });

    return PendingRevalidationReport(
      checked: events.length,
      conflicts: detected.length,
    );
  }
}
