import 'projections/customer_loyalty_store.dart';
import 'payloads/customer_card_assigned_payload.dart';
import 'payloads/customer_card_batch_issued_payload.dart';
import 'payloads/loyalty_program_saved_payload.dart';
import 'projections/customer_card_store.dart';
import 'projections/supplier_order_layout_store.dart';
import 'payloads/supplier_order_layout_saved_payload.dart';
import 'payloads/recurso_inventario_eliminado_payload.dart';
import 'projections/supplier_order_projection_store.dart';
import 'supplier_order_operation.dart';
import 'payloads/operacion_venta_conciliada_payload.dart';
import 'projections/sale_reconciliation_store.dart';
import 'projections/sale_adjustment_store.dart';
import 'payloads/venta_anulada_payload.dart';
import 'payloads/devolucion_venta_registrada_payload.dart';
import 'payloads/proveedor_creado_payload.dart';
import 'payloads/proveedor_actualizado_payload.dart';
import 'projections/proveedor_projection_store.dart';
import 'projections/variant_inventory_memory_store.dart';
import 'projections/cash_projection_store.dart';
import 'projections/account_balance_baseline_projection_store.dart';
import 'payloads/cliente_actualizado_payload.dart';
import 'projections/customer_credit_store.dart';
import 'payloads/abono_cliente_registrado_payload.dart';
import 'payloads/cliente_creado_payload.dart';
import 'projections/cliente_projection_store.dart';
import 'projections/confirmed_sale_store.dart';
import 'payloads/venta_confirmada_payload.dart';
import 'models/sync_event.dart';
import 'payloads/categoria_actualizada_payload.dart';
import 'payloads/categoria_creada_payload.dart';
import 'payloads/categoria_eliminada_payload.dart';
import 'payloads/categoria_movida_payload.dart';
import 'payloads/producto_creado_payload.dart';
import 'payloads/producto_actualizado_payload.dart';
import 'payloads/recurso_inventario_creado_payload.dart';
import 'payloads/recurso_inventario_actualizado_payload.dart';
import 'payloads/movimiento_inventario_registrado_payload.dart';
import 'payloads/categoria_financiera_creada_payload.dart';
import 'payloads/movimiento_financiero_registrado_payload.dart';
import 'payloads/saldo_cuenta_inicial_declarado_payload.dart';
import 'projections/categoria_projection_store.dart';
import 'projections/financial_category_projection_store.dart';
import 'projections/financial_entry_projection_store.dart';
import 'projections/inventory_projection_store.dart';
import 'projections/producto_projection_store.dart';

class ServerEchoAcknowledger {
  ServerEchoAcknowledger({
    this.saleAdjustmentStore,
    this.saleReconciliationStore,
    this.variantInventoryMemoryStore,
    this.cashProjectionStore,
    this.accountBalanceBaselineProjectionStore,
    this.confirmedSaleStore,
    this.customerCreditStore,
    this.supplierOrderLayoutStore,
    this.customerCardStore,
    this.customerLoyaltyStore,
    this.supplierOrderStore,
    this.clienteProjectionStore,
    this.proveedorProjectionStore,
    required CategoriaProjectionStore categoriaProjectionStore,
    ProductoProjectionStore? productoProjectionStore,
    InventoryProjectionStore? inventoryProjectionStore,
    FinancialCategoryProjectionStore? financialCategoryProjectionStore,
    FinancialEntryProjectionStore? financialEntryProjectionStore,
  }) : _categoriaProjectionStore = categoriaProjectionStore,
       _productoProjectionStore = productoProjectionStore,
       _inventoryProjectionStore = inventoryProjectionStore,
       _financialCategoryProjectionStore = financialCategoryProjectionStore,
       _financialEntryProjectionStore = financialEntryProjectionStore;

  final SaleAdjustmentStore? saleAdjustmentStore;
  final SaleReconciliationStore? saleReconciliationStore;
  final VariantInventoryMemoryStore? variantInventoryMemoryStore;
  final CashProjectionStore? cashProjectionStore;
  final AccountBalanceBaselineProjectionStore?
  accountBalanceBaselineProjectionStore;
  final SupplierOrderLayoutStore? supplierOrderLayoutStore;
  final CustomerCardStore? customerCardStore;
  final CustomerLoyaltyStore? customerLoyaltyStore;
  final SupplierOrderProjectionStore? supplierOrderStore;
  final ClienteProjectionStore? clienteProjectionStore;
  final ProveedorProjectionStore? proveedorProjectionStore;
  final ConfirmedSaleStore? confirmedSaleStore;
  final CustomerCreditStore? customerCreditStore;
  final CategoriaProjectionStore _categoriaProjectionStore;
  final ProductoProjectionStore? _productoProjectionStore;
  final InventoryProjectionStore? _inventoryProjectionStore;
  final FinancialCategoryProjectionStore? _financialCategoryProjectionStore;
  final FinancialEntryProjectionStore? _financialEntryProjectionStore;

  Future<void> acknowledge(SyncEvent event) async {
    final serverSequence = event.serverSequence;
    if (serverSequence == null) return;
    if (event.eventType == CustomerCardAssignedPayload.eventType) {
      await customerLoyaltyStore?.acknowledge(event, serverSequence);
      return;
    }
    if (event.eventType == LoyaltyProgramSavedPayload.eventType ||
        event.eventType == CustomerCardBatchIssuedPayload.eventType) {
      await customerCardStore?.acknowledge(event, serverSequence);
      return;
    }
    if (SupplierOrderOperation.eventTypes.contains(event.eventType)) {
      await supplierOrderStore?.acknowledge(event.aggregateId, serverSequence);
      await supplierOrderStore?.acknowledgeEffects(event);
      return;
    }
    if (event.eventType == SupplierOrderLayoutSavedPayload.eventType) {
      await supplierOrderLayoutStore?.acknowledge(
        event.aggregateId,
        serverSequence,
      );
      return;
    }
    await cashProjectionStore?.acknowledge(event.eventId, serverSequence);

    switch (event.eventType) {
      case OperacionVentaConciliadaPayload.eventType:
        await saleReconciliationStore?.acknowledge(event);
        return;
      case VentaAnuladaPayload.eventType:
      case DevolucionVentaRegistradaPayload.eventType:
        await saleAdjustmentStore?.acknowledge(event.eventId, serverSequence);
        return;
      case SaldoCuentaInicialDeclaradoPayload.eventType:
        await accountBalanceBaselineProjectionStore?.acknowledge(
          event.eventId,
          serverSequence,
        );
        return;
      case AbonoClienteRegistradoPayload.eventType:
        await customerCreditStore?.acknowledge(event.eventId, serverSequence);
        return;
      case ProveedorActualizadoPayload.eventType:
      case ProveedorCreadoPayload.eventType:
        await proveedorProjectionStore?.advanceServerSequence(
          event.aggregateId,
          serverSequence,
        );
        return;
      case ClienteActualizadoPayload.eventType:
      case ClienteCreadoPayload.eventType:
        await clienteProjectionStore?.advanceServerSequence(
          event.aggregateId,
          serverSequence,
        );
        return;
      case VentaConfirmadaPayload.eventType:
        await confirmedSaleStore?.acknowledge(event.eventId, serverSequence);
        return;
      case CategoriaCreadaPayload.eventType:
      case CategoriaActualizadaPayload.eventType:
        await _categoriaProjectionStore.advanceLastServerSequence(
          event.aggregateId,
          serverSequence,
        );
        return;
      case CategoriaMovidaPayload.eventType:
        final payload = CategoriaMovidaPayload.fromJson(event.payload);
        await _categoriaProjectionStore.advanceLastServerSequence(
          event.aggregateId,
          serverSequence,
        );
        await _categoriaProjectionStore.advanceLastServerSequence(
          payload.categoriaDesplazadaId,
          serverSequence,
        );
        return;
      case CategoriaEliminadaPayload.eventType:
        final payload = CategoriaEliminadaPayload.fromJson(event.payload);
        for (final product in payload.productosVinculados) {
          await _productoProjectionStore?.advanceProductLastServerSequence(
            product.productoId,
            serverSequence,
          );
        }
        for (final category in payload.categoriasDesplazadas) {
          await _categoriaProjectionStore.advanceLastServerSequence(
            category.categoriaId,
            serverSequence,
          );
        }
        return;
      case ProductoActualizadoPayload.eventType:
      case ProductoCreadoPayload.eventType:
        await variantInventoryMemoryStore?.advanceEventServerSequence(
          event.eventId,
          serverSequence,
        );
        await _productoProjectionStore?.advanceLastServerSequence(
          event.aggregateId,
          serverSequence,
        );
        return;
      case RecursoInventarioCreadoPayload.eventType:
        await _inventoryProjectionStore?.advanceCreationServerSequence(
          inventoryItemId: event.aggregateId,
          eventId: event.eventId,
          serverSequence: serverSequence,
        );
        return;
      case RecursoInventarioEliminadoPayload.eventType:
      case RecursoInventarioActualizadoPayload.eventType:
        await _inventoryProjectionStore?.advanceEventServerSequence(
          inventoryItemId: event.aggregateId,
          eventId: event.eventId,
          serverSequence: serverSequence,
          includesBalance: false,
        );
        return;
      case MovimientoInventarioRegistradoPayload.eventType:
        await _inventoryProjectionStore?.advanceEventServerSequence(
          inventoryItemId: event.aggregateId,
          eventId: event.eventId,
          serverSequence: serverSequence,
          includesBalance: true,
        );
        return;
      case CategoriaFinancieraCreadaPayload.eventType:
        await _financialCategoryProjectionStore?.advanceServerSequence(
          event.aggregateId,
          serverSequence,
        );
        return;
      case MovimientoFinancieroRegistradoPayload.eventType:
        await _financialEntryProjectionStore?.advanceServerSequence(
          event.eventId,
          serverSequence,
        );
        return;
    }
  }
}
