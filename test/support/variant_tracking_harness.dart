import 'package:pos_flutter/application/sync/payloads/loyalty_points_redeemed_payload.dart';
import 'package:pos_flutter/application/sync/handlers/customer_loyalty_event_handler.dart';
import 'package:pos_flutter/application/sync/payloads/customer_card_assigned_payload.dart';
import 'package:pos_flutter/application/sync/payloads/cliente_venta_borrador_seleccionado_payload.dart';
import 'package:pos_flutter/data/local/drift/drift_customer_loyalty_store.dart';
import 'package:pos_flutter/data/local/drift/drift_cliente_projection_store.dart';
import 'package:pos_flutter/application/sync/handlers/cliente_event_handler.dart';
import 'package:pos_flutter/application/sync/payloads/cliente_creado_payload.dart';
import 'package:pos_flutter/application/sync/handlers/abono_cliente_event_handler.dart';
import 'package:pos_flutter/application/sync/payloads/abono_cliente_registrado_payload.dart';
import 'package:pos_flutter/data/local/drift/drift_customer_credit_store.dart';
import 'package:pos_flutter/data/local/drift/drift_customer_card_store.dart';
import 'package:pos_flutter/application/sync/handlers/customer_card_event_handler.dart';
import 'package:pos_flutter/application/sync/payloads/customer_card_batch_issued_payload.dart';
import 'package:pos_flutter/application/sync/payloads/loyalty_program_saved_payload.dart';
import 'package:pos_flutter/data/local/drift/drift_supplier_order_layout_store.dart';
import 'package:pos_flutter/application/sync/handlers/supplier_order_layout_event_handler.dart';
import 'package:pos_flutter/application/sync/payloads/supplier_order_layout_saved_payload.dart';
import 'package:pos_flutter/data/local/drift/drift_supplier_order_store.dart';
import 'package:pos_flutter/application/sync/supplier_order_operation.dart';
import 'package:pos_flutter/application/sync/handlers/supplier_order_event_handler.dart';
import 'package:pos_flutter/application/sync/handlers/tarifa_venta_borrador_cambiada_event_handler.dart';
import 'package:pos_flutter/application/sync/payloads/tarifa_venta_borrador_cambiada_payload.dart';
import 'package:pos_flutter/application/sync/sale_adjustment_availability.dart';
import 'package:http/http.dart' as http;
import 'package:pos_flutter/application/commands/ventas/sale_reconciliation_command_service.dart';
import 'package:pos_flutter/application/sync/handlers/sale_reconciliation_event_handler.dart';
import 'package:pos_flutter/application/sync/payloads/operacion_venta_conciliada_payload.dart';
import 'package:pos_flutter/data/local/drift/drift_sale_reconciliation_store.dart';
import 'package:pos_flutter/application/commands/caja/caja_command_service.dart';
import 'package:pos_flutter/application/commands/ventas/sale_adjustment_command_service.dart';
import 'package:pos_flutter/application/sync/handlers/cash_event_handler.dart';
import 'package:pos_flutter/application/sync/handlers/sale_adjustment_event_handler.dart';
import 'package:pos_flutter/application/sync/payloads/caja_abierta_payload.dart';
import 'package:pos_flutter/application/sync/payloads/caja_cerrada_payload.dart';
import 'package:pos_flutter/application/sync/payloads/venta_anulada_payload.dart';
import 'package:pos_flutter/application/sync/payloads/devolucion_venta_registrada_payload.dart';
import 'package:pos_flutter/data/local/drift/drift_cash_projection_store.dart';
import 'package:pos_flutter/data/local/drift/drift_sale_adjustment_store.dart';
import 'package:pos_flutter/application/sync/handlers/proveedor_creado_event_handler.dart';
import 'package:pos_flutter/application/sync/handlers/proveedor_actualizado_event_handler.dart';
import 'package:pos_flutter/application/sync/payloads/proveedor_creado_payload.dart';
import 'package:pos_flutter/application/sync/payloads/proveedor_actualizado_payload.dart';
import 'package:pos_flutter/data/local/drift/drift_proveedor_projection_store.dart';
import 'package:pos_flutter/application/sync/sync_preflight_service.dart';
import 'package:pos_flutter/application/sync/models/sync_preflight_report.dart';
import 'package:pos_flutter/application/sync/pending_event_revalidator.dart';
import 'package:pos_flutter/application/sync/remote_event_preparer.dart';
import 'package:pos_flutter/application/sync/categoria_eliminada_conflict_projection_restorer.dart';
import 'package:pos_flutter/application/sync/categoria_conflict_projection_restorer.dart';
import 'package:pos_flutter/application/sync/categoria_movida_conflict_projection_restorer.dart';
import 'package:pos_flutter/application/sync/sync_conflict_projection_cleaner.dart';
import 'package:pos_flutter/application/sync/sync_endpoint_config.dart';
import 'package:pos_flutter/application/sync/sync_push_service.dart';
import 'package:pos_flutter/application/sync/sync_pull_service.dart';
import 'package:pos_flutter/data/local/drift/drift_espacio_projection_store.dart';
import 'package:drift/drift.dart' show OrderingTerm;
import 'package:drift/native.dart';
import 'package:pos_flutter/application/commands/articulos/crear_articulo_command.dart';
import 'package:pos_flutter/application/commands/articulos/crear_articulo_recipe_component_command.dart';
import 'package:pos_flutter/application/commands/articulos/crear_articulo_variante_command.dart';
import 'package:pos_flutter/application/commands/articulos/inventory_resource_resolver.dart';
import 'package:pos_flutter/application/commands/articulos/producto_command_service.dart';
import 'package:pos_flutter/application/commands/articulos/producto_inventory_update_result.dart';
import 'package:pos_flutter/application/commands/inventario/inventory_command_service.dart';
import 'package:pos_flutter/application/commands/local_command_context.dart';
import 'package:pos_flutter/application/commands/ventas/venta_borrador_command_service.dart';
import 'package:pos_flutter/application/commands/ventas/venta_command_service.dart';
import 'package:pos_flutter/application/sync/handlers/venta_confirmada_event_handler.dart';
import 'package:pos_flutter/application/sync/payloads/venta_confirmada_payload.dart';
import 'package:pos_flutter/data/local/drift/drift_confirmed_sale_store.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/config/app_config_controller.dart';
import 'package:pos_flutter/application/sync/event_processor.dart';
import 'package:pos_flutter/application/sync/handlers/inventory_discard_event_handler.dart';
import 'package:pos_flutter/application/sync/handlers/inventory_event_handler.dart';
import 'package:pos_flutter/application/sync/handlers/inventory_event_registry.dart';
import 'package:pos_flutter/application/sync/handlers/producto_event_handler.dart';
import 'package:pos_flutter/application/sync/handlers/producto_event_registry.dart';
import 'package:pos_flutter/application/sync/handlers/venta_borrador_event_handler.dart';
import 'package:pos_flutter/application/sync/inventory_discard_policy.dart';
import 'package:pos_flutter/application/sync/models/sync_event.dart';
import 'package:pos_flutter/application/sync/payloads/producto_agregado_borrador_payload.dart';
import 'package:pos_flutter/application/sync/remote_event_applier.dart';
import 'package:pos_flutter/application/sync/server_echo_acknowledger.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/drift/drift_categoria_projection_store.dart';
import 'package:pos_flutter/data/local/drift/drift_inventory_projection_store.dart';
import 'package:pos_flutter/data/local/drift/drift_local_event_store.dart';
import 'package:pos_flutter/data/local/drift/drift_producto_projection_store.dart';
import 'package:pos_flutter/data/local/drift/drift_sync_persistence.dart';
import 'package:pos_flutter/data/local/drift/drift_synced_event_store.dart';
import 'package:pos_flutter/data/local/drift/drift_variant_inventory_memory_store.dart';
import 'package:pos_flutter/data/local/drift/drift_variant_inventory_tracking_store.dart';
import 'package:pos_flutter/data/repositories/unidad_inventario_repository_impl.dart';
import 'package:pos_flutter/domain/articulos/sale_configuration.dart';
import 'package:pos_flutter/domain/inventario/inventory_unit_ids.dart';

/// Commands, event store and projections used in production, against isolated SQLite.
class VariantTrackingHarness {
  VariantTrackingHarness({
    AppMode mode = AppMode.standalone,
    AppDatabase? database,
    this.isolatedSyncHarness = false,
    SaleAdjustmentAvailability Function(AppConfigController)?
    availabilityFactory,
    this.context = const LocalCommandContext(
      deviceId: 'phase3-device',
      userId: 'phase3-user',
    ),
  }) : db = database ?? AppDatabase.forTesting(NativeDatabase.memory()) {
    config = AppConfigController(
      AppConfig.initial.copyWith(mode: mode, setupCompleted: true),
    );
    availability = availabilityFactory?.call(config);
    inventory = DriftInventoryProjectionStore(
      inventoryDao: InventoryDao(db),
      unitDao: UnitDao(db),
    );
    products = DriftProductoProjectionStore(productoDao: ProductoDao(db));
    memory = DriftVariantInventoryMemoryStore(
      dao: VariantInventoryMemoryDao(db),
    );
    tracking = DriftVariantInventoryTrackingStore(
      inventoryDao: InventoryDao(db),
      productoDao: ProductoDao(db),
    );
    categories = DriftCategoriaProjectionStore(categoriaDao: CategoriaDao(db));
    history = DriftSyncPersistence(
      db: db,
      eventDao: EventDao(db),
      eventRefDao: EventRefDao(db),
      syncCheckpointDao: SyncCheckpointDao(db),
    );
    processor = EventProcessor(
      handlers: {
        LoyaltyPointsRedeemedPayload.eventType: CustomerLoyaltyEventHandler(
          loyalty,
          db.saleDao,
        ).apply,
        CustomerCardAssignedPayload.eventType: CustomerLoyaltyEventHandler(
          loyalty,
          db.saleDao,
        ).apply,
        ClienteVentaBorradorSeleccionadoPayload.eventType:
            CustomerLoyaltyEventHandler(loyalty, db.saleDao).apply,
        ClienteCreadoPayload.eventType: ClienteEventHandler(clientes).apply,
        AbonoClienteRegistradoPayload.eventType: AbonoClienteEventHandler(
          DriftCustomerCreditStore(db),
          cash: cashHandler,
        ).apply,
        CustomerCardBatchIssuedPayload.eventType: CustomerCardEventHandler(
          cards,
        ).apply,
        LoyaltyProgramSavedPayload.eventType: CustomerCardEventHandler(
          cards,
        ).apply,
        SupplierOrderLayoutSavedPayload.eventType:
            SupplierOrderLayoutEventHandler(layouts).apply,
        for (final type in SupplierOrderOperation.eventTypes)
          type: SupplierOrderEventHandler(orders).apply,
        TarifaVentaBorradorCambiadaPayload.eventType:
            TarifaVentaBorradorCambiadaEventHandler(db.saleDao).apply,
        CajaAbiertaPayload.eventType: cashHandler.apply,
        CajaCerradaPayload.eventType: cashHandler.apply,
        OperacionVentaConciliadaPayload.eventType: reconciliationHandler.apply,
        VentaAnuladaPayload.eventType: adjustmentHandler.apply,
        DevolucionVentaRegistradaPayload.eventType: adjustmentHandler.apply,
        ProveedorCreadoPayload.eventType: ProveedorCreadoEventHandler(
          suppliers,
        ).apply,
        ProveedorActualizadoPayload.eventType: ProveedorActualizadoEventHandler(
          suppliers,
        ).apply,
        ...productoEventHandlers(
          ProductoEventHandler(
            products,
            proveedorProjectionStore: suppliers,
            variantInventoryMemoryStore: memory,
            inventoryProjectionStore: inventory,
          ),
        ),
        ...inventoryEventHandlers(
          InventoryEventHandler(
            inventory,
            trackingStore: tracking,
            discardHandler: InventoryDiscardEventHandler(
              inventoryStore: inventory,
              productStore: products,
              trackingStore: tracking,
              history: history,
              policy: InventoryDiscardPolicy(
                trackingStore: tracking,
                memoryStore: memory,
              ),
              isStandalone: () => config.config.mode == AppMode.standalone,
            ),
          ),
        ),
        VentaConfirmadaPayload.eventType: VentaConfirmadaEventHandler(
          DriftConfirmedSaleStore(db),
          cash: cashHandler,
        ).apply,
        ProductoAgregadoBorradorPayload.eventType: VentaBorradorEventHandler(
          SaleDao(db),
        ).apply,
      },
    );
    events = DriftLocalEventStore(
      db: db,
      eventDao: EventDao(db),
      eventRefDao: EventRefDao(db),
      eventProcessor: processor,
      appConfigController: config,
    );
    final units = UnidadInventarioRepositoryImpl(unitDao: UnitDao(db));
    commands = ProductoCommandService(
      eventStore: events,
      proveedorProjectionStore: suppliers,
      commandContext: context,
      categoriaProjectionStore: categories,
      syncedEventHistory: history,
      unidadInventarioRepository: units,
      inventoryProjectionStore: inventory,
      productoProjectionStore: products,
      variantInventoryMemoryStore: memory,
      variantInventoryTrackingStore: tracking,
    );
    inventoryCommands = InventoryCommandService(
      eventStore: events,
      commandContext: context,
      inventoryProjectionStore: inventory,
    );
    drafts = VentaBorradorCommandService(
      store: SaleDao(db),
      products: products,
      units: units,
      events: events,
      context: context,
    );
    sales = VentaCommandService(
      cash: cash,
      drafts: SaleDao(db),
      products: products,
      inventory: inventory,
      events: events,
      context: context,
    );
    resolver = InventoryResourceResolver(
      memoryStore: memory,
      trackingStore: tracking,
      inventoryStore: inventory,
    );
    cleaner = SyncConflictProjectionCleaner(
      supplierOrderLayoutStore: layouts,
      customerCardStore: cards,
      customerLoyaltyStore: loyalty,
      supplierOrderStore: orders,
      proveedorProjectionStore: suppliers,
      espacioProjectionStore: DriftEspacioProjectionStore(
        espacioDao: EspacioDao(db),
      ),
      categoriaProjectionStore: categories,
      categoriaConflictProjectionRestorer: CategoriaConflictProjectionRestorer(
        categories,
      ),
      categoriaMovidaConflictProjectionRestorer:
          CategoriaMovidaConflictProjectionRestorer(categories),
      productoProjectionStore: products,
      inventoryProjectionStore: inventory,
    );
    remote = RemoteEventApplier(
      remoteEventPreparer: RemoteEventPreparer(
        syncPersistence: history,
        conflictProjectionCleaner: cleaner,
        categoriaEliminadaConflictProjectionRestorer:
            CategoriaEliminadaConflictProjectionRestorer(categories, products),
      ),
      eventStore: DriftSyncedEventStore(db: db),
      eventProcessor: processor,
      serverEchoAcknowledger: ServerEchoAcknowledger(
        supplierOrderLayoutStore: layouts,
        customerCardStore: cards,
        clienteProjectionStore: clientes,
        customerLoyaltyStore: loyalty,
        supplierOrderStore: orders,
        saleAdjustmentStore: adjustmentStore,
        saleReconciliationStore: reconciliationStore,
        cashProjectionStore: cashStore,
        proveedorProjectionStore: suppliers,
        confirmedSaleStore: DriftConfirmedSaleStore(db),
        categoriaProjectionStore: categories,
        productoProjectionStore: products,
        inventoryProjectionStore: inventory,
        variantInventoryMemoryStore: memory,
      ),
    );
  }
  final bool isolatedSyncHarness;
  late final SaleAdjustmentAvailability? availability;
  late final cashStore = DriftCashProjectionStore(db);
  late final cashHandler = CashEventHandler(cashStore);
  late final cash = CajaCommandService(
    store: cashStore,
    events: events,
    context: context,
    config: config,
  );
  late final reconciliationStore = DriftSaleReconciliationStore(db);
  late final reconciliationHandler = SaleReconciliationEventHandler(
    store: reconciliationStore,
    config: config,
    isolatedSyncHarness: isolatedSyncHarness,
    availability: availability,
  );
  late final reconciliations = SaleReconciliationCommandService(
    store: reconciliationStore,
    events: events,
    config: config,
    context: context,
    isolatedSyncHarness: isolatedSyncHarness,
    availability: availability,
  );
  late final adjustmentStore = DriftSaleAdjustmentStore(db);
  late final adjustmentHandler = SaleAdjustmentEventHandler(
    store: adjustmentStore,
    cash: cashStore,
    config: config,
    isolatedSyncHarness: isolatedSyncHarness,
    availability: availability,
  );
  late final adjustments = SaleAdjustmentCommandService(
    store: adjustmentStore,
    events: events,
    config: config,
    context: context,
    isolatedSyncHarness: isolatedSyncHarness,
    availability: availability,
  );
  final LocalCommandContext context;
  final AppDatabase db;
  late final cards = DriftCustomerCardStore(db);
  late final loyalty = DriftCustomerLoyaltyStore(db);
  late final clientes = DriftClienteProjectionStore(db.clienteDao);
  late final layouts = DriftSupplierOrderLayoutStore(db);
  late final orders = DriftSupplierOrderStore(db);
  late final suppliers = DriftProveedorProjectionStore(db.proveedorDao);
  late final AppConfigController config;
  late final DriftInventoryProjectionStore inventory;
  late final DriftProductoProjectionStore products;
  late final DriftVariantInventoryMemoryStore memory;
  late final DriftVariantInventoryTrackingStore tracking;
  late final DriftCategoriaProjectionStore categories;
  late final DriftSyncPersistence history;
  late final EventProcessor processor;
  late final DriftLocalEventStore events;
  late final ProductoCommandService commands;
  late final InventoryCommandService inventoryCommands;
  late final VentaBorradorCommandService drafts;
  late final VentaCommandService sales;
  late final InventoryResourceResolver resolver;
  late final RemoteEventApplier remote;
  late final SyncConflictProjectionCleaner cleaner;

  Future<({String productId, String variantId, String? resourceId})> create({
    bool tracked = true,
    String? initial,
    String name = 'Artículo',
    String? standardCost,
    SaleConfiguration sale = const UnitSaleConfiguration(),
    String unit = InventoryUnitIds.piece,
  }) async {
    await commands.crearArticulo(
      CrearArticuloCommand.conVariantes(
        nombre: name,
        saleConfiguration: sale,
        variantes: [
          CrearArticuloVarianteCommand(
            nombre: null,
            precioVenta: '10',
            costoEstandar: standardCost,
            inventoryUnitId: tracked ? unit : null,
            initialStockQuantity: initial,
          ),
        ],
      ),
    );
    final product = (await db.select(db.products).get()).last;
    final variant = (await products.snapshot(product.id)).variantes.single;
    return (
      productId: product.id,
      variantId: variant.id,
      resourceId: variant.inventoryItemId,
    );
  }

  Future<ProductoInventoryUpdateResult> save(
    String productId,
    String variantId, {
    bool tracked = false,
    String? selected,
    String? initial,
    List<CrearArticuloRecipeComponentCommand> recipe = const [],
    String name = 'Artículo',
    String unit = InventoryUnitIds.piece,
  }) async {
    final p = (await products.findProductById(productId))!;
    return commands.actualizarArticulo(
      productId: productId,
      baseEventId: p.lastEventId!,
      variantIds: [variantId],
      command: CrearArticuloCommand.conVariantes(
        nombre: name,
        saleConfiguration: p.saleConfiguration,
        variantes: [
          CrearArticuloVarianteCommand(
            nombre: null,
            precioVenta: '10',
            costoEstandar: null,
            inventoryUnitId: tracked ? unit : null,
            existingInventoryItemId: selected,
            initialStockQuantity: initial,
            recipeComponents: recipe,
          ),
        ],
      ),
    );
  }

  SyncPushService push(String url, {http.Client? client}) => SyncPushService(
    syncPersistence: history,
    endpointConfig: SyncEndpointConfig(initialBaseUrl: url),
    conflictProjectionCleaner: cleaner,
    client: client,
  );
  SyncPreflightService preflight(String url) => SyncPreflightService(
    syncPersistence: history,
    endpointConfig: SyncEndpointConfig(initialBaseUrl: url),
    commandContext: context,
    remoteEventApplier: remote,
    pendingEventRevalidator: PendingEventRevalidator(
      supplierOrderLayoutStore: layouts,
      customerCardStore: cards,
      supplierOrderStore: orders,
      proveedorProjectionStore: suppliers,
      syncPersistence: history,
      syncedEventHistory: history,
      espacioProjectionStore: DriftEspacioProjectionStore(
        espacioDao: EspacioDao(db),
      ),
      categoriaProjectionStore: categories,
      productoProjectionStore: products,
      inventoryProjectionStore: inventory,
      categoriaConflictProjectionRestorer: CategoriaConflictProjectionRestorer(
        categories,
      ),
      categoriaMovidaConflictProjectionRestorer:
          CategoriaMovidaConflictProjectionRestorer(categories),
      categoriaEliminadaConflictProjectionRestorer:
          CategoriaEliminadaConflictProjectionRestorer(categories, products),
    ),
  );

  SyncPullService pull(String url) => SyncPullService(
    syncPersistence: history,
    remoteEventApplier: remote,
    endpointConfig: SyncEndpointConfig(initialBaseUrl: url),
    commandContext: context,
  );

  Future<SyncPreflightReport> preflightThenPull(String url) async {
    final service = preflight(url);
    final report = await service.preflightPendingEvents();
    if (report.requiresFullPullBeforePush) {
      await pull(url).pullAvailableEvents();
      await service.revalidatePendingEvents();
    }
    return report;
  }

  Future<List<SyncEvent>> storedEvents() async {
    final rows = await (db.select(
      db.events,
    )..orderBy([(e) => OrderingTerm.asc(e.localSequence)])).get();
    return [for (final row in rows) (await history.eventById(row.eventId))!];
  }
}
