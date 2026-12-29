import '../../application/device_names/device_names_resolver.dart';
import '../../application/device_names/device_names_runtime.dart';
import '../../application/device_names/device_names_service.dart';
import '../../application/device_names/device_directory_repository.dart';
import '../../application/device_names/device_adoption_repository.dart';
import '../../data/device_names/http_device_names_transport.dart';
import '../../application/sync/card_payment_availability.dart';
import '../../application/sync/cash_rounding_availability.dart';
import '../../application/commands/ventas/precio_linea_venta_borrador_command_service.dart';
import '../../application/sync/handlers/precio_linea_venta_borrador_cambiado_event_handler.dart';
import '../../application/sync/payloads/precio_linea_venta_borrador_cambiado_payload.dart';
import '../../application/sync/line_pricing_availability.dart';
import '../../application/sync/payloads/loyalty_points_redeemed_payload.dart';
import '../../application/customer_cards/customer_card_reprint_service.dart';
import '../../application/customer_cards/customer_card_renderer.dart';
import '../../domain/repositories/customer_card_repository.dart';
import '../../application/commands/customer_cards/customer_loyalty_command_service.dart';
import '../../application/sync/handlers/customer_loyalty_event_handler.dart';
import '../../application/sync/projections/customer_loyalty_store.dart';
import '../../application/sync/payloads/customer_card_assigned_payload.dart';
import '../../application/sync/payloads/cliente_venta_borrador_seleccionado_payload.dart';
import '../../application/sync/projections/customer_card_store.dart';
import '../../application/sync/handlers/customer_card_event_handler.dart';
import '../../application/sync/payloads/customer_card_batch_issued_payload.dart';
import '../../application/sync/payloads/loyalty_program_saved_payload.dart';
import '../../application/commands/customer_cards/customer_card_command_service.dart';
import '../../application/sync/projections/supplier_order_layout_store.dart';
import '../../application/sync/payloads/supplier_order_layout_saved_payload.dart';
import '../../application/sync/handlers/supplier_order_layout_event_handler.dart';
import '../../application/commands/proveedores/supplier_order_layout_command_service.dart';
import '../../application/barcode_printing/barcode_print_catalog.dart';
import '../../application/barcode_printing/barcode_print_renderer.dart';
import '../../application/barcode_printing/barcode_print_output.dart';
import '../../data/local/barcode_printing/drift_barcode_print_catalog.dart';
import '../../data/local/barcode_printing/barcode_catalog_pdf.dart';
import '../../data/local/barcode_printing/system_barcode_print_output.dart';
import '../../application/sync/models/sync_availability_snapshot.dart';
import '../../application/barcodes/barcode_generation_service.dart';
import '../../application/barcodes/barcode_provenance_store.dart';
import '../../data/local/barcodes/drift_barcode_provenance_store.dart';
import '../../data/local/barcodes/drift_barcode_allocation_store.dart';
import '../../data/local/barcodes/barcode_consumption_fence.dart';
import '../../data/local/barcodes/http_barcode_reservation_gateway.dart';
import '../../application/sync/sync_activity.dart';
import '../../application/sync/sync_status_controller.dart';
import '../../data/local/drift/drift_sync_status_store.dart';
import '../../application/sync/projections/supplier_order_projection_store.dart';
import '../../application/sync/handlers/supplier_order_event_handler.dart';
import '../../application/sync/supplier_order_operation.dart';
import '../../application/commands/proveedores/supplier_order_command_service.dart';
import '../../application/sync/supplier_replenishment_availability.dart';
import '../../application/sync/sync_installation.dart';
import '../../application/commands/caja/shared_cash_online_gateway.dart';
import '../../data/repositories/http_shared_cash_online_gateway.dart';
import 'package:http/http.dart' as http;
import '../../application/reports/reports_access_service.dart';
import '../../application/reports/reports_access_store.dart';
import '../../application/sync/sync_network_gate.dart';
import '../../data/local/sync/guarded_sync_client.dart';
import '../../application/recovery/recovery_package_service.dart';
import '../../application/sync/handlers/tarifa_venta_borrador_cambiada_event_handler.dart';
import '../../application/sync/payloads/tarifa_venta_borrador_cambiada_payload.dart';
import '../../application/sync/offer_pricing_availability.dart';
import '../../application/sync/sync_capability_store.dart';
import '../../application/sync/sale_adjustment_availability.dart';
import '../../data/local/sync/sync_capability_file_store.dart';
import '../../application/sync/payloads/operacion_venta_conciliada_payload.dart';
import '../../application/sync/projections/sale_reconciliation_store.dart';
import '../../data/local/drift/drift_sale_reconciliation_store.dart';
import '../../application/sync/handlers/sale_reconciliation_event_handler.dart';
import '../../application/commands/ventas/sale_reconciliation_command_service.dart';
import '../../application/commands/ventas/sale_adjustment_command_service.dart';
import '../../application/sync/handlers/sale_adjustment_event_handler.dart';
import '../../application/sync/payloads/venta_anulada_payload.dart';
import '../../application/sync/payloads/devolucion_venta_registrada_payload.dart';
import '../../application/sync/projections/sale_adjustment_store.dart';
import '../../data/local/drift/drift_sale_adjustment_store.dart';
import '../../domain/repositories/sale_adjustment_repository.dart';
import '../../data/repositories/sale_adjustment_repository_impl.dart';
import '../../application/weighing/scale_gateway.dart';
import '../../application/weighing/scale_settings_controller.dart';
import '../../application/weighing/scale_settings_store.dart';
import '../../application/weighing/scale_session_service.dart';
import '../../application/printing/printer_gateway.dart';
import '../../application/printing/ticket_encoder.dart';
import '../../application/printing/printer_settings_controller.dart';
import '../../application/printing/printer_settings_store.dart';
import '../../application/printing/ticket_print_service.dart';
import '../../application/commands/edicion_masiva/edicion_masiva_command_service.dart';
import '../../application/edicion_masiva/catalogo_edicion_masiva.dart';
import '../../data/local/drift/drift_diario_edicion_masiva.dart';
import '../../data/repositories/drift_catalogo_edicion_masiva.dart';
import '../../application/commands/proveedores/proveedor_command_service.dart';
import '../../application/sync/projections/proveedor_projection_store.dart';
import '../../application/sync/handlers/proveedor_creado_event_handler.dart';
import '../../application/sync/handlers/proveedor_actualizado_event_handler.dart';
import '../../application/sync/payloads/proveedor_creado_payload.dart';
import '../../application/sync/payloads/proveedor_actualizado_payload.dart';
import '../../application/sync/handlers/cotizacion_recuperada_event_handler.dart';
import '../../application/sync/payloads/cotizacion_recuperada_payload.dart';
import '../../application/sync/quotation_recovery_validator.dart';
import '../../application/sync/handlers/inventory_discard_event_handler.dart';
import '../../application/commands/cotizaciones/cotizacion_command_service.dart';
import '../../application/sync/handlers/cotizacion_guardada_event_handler.dart';
import '../../application/sync/payloads/cotizacion_guardada_payload.dart';
import '../../application/sync/projections/quotation_projection_store.dart';
import '../../domain/repositories/quotation_repository.dart';
import '../../data/repositories/quotation_repository_impl.dart';
import '../../application/sync/inventory_discard_policy.dart';
import '../../application/import/articulo_import_batch_service.dart';
import '../../application/commands/caja/caja_command_service.dart';
import '../../application/commands/cuenta/cuenta_command_service.dart';
import '../../application/sync/handlers/cash_event_handler.dart';
import '../../application/sync/handlers/account_balance_baseline_event_handler.dart';
import '../../application/sync/projections/cash_projection_store.dart';
import '../../application/sync/projections/account_balance_baseline_projection_store.dart';
import '../../application/sync/payloads/caja_abierta_payload.dart';
import '../../application/sync/payloads/caja_compartida_actualizada_payload.dart';
import '../../application/sync/payloads/caja_cerrada_payload.dart';
import '../../application/sync/payloads/saldo_cuenta_inicial_declarado_payload.dart';
import '../../application/commands/creditos/credito_command_service.dart';
import '../../application/commands/finanzas/categoria_financiera_command_service.dart';
import '../../application/commands/finanzas/movimiento_financiero_command_service.dart';
import '../../domain/repositories/collection_repository.dart';
import '../../data/repositories/collection_repository_impl.dart';
import '../../application/sync/handlers/abono_cliente_event_handler.dart';
import '../../application/sync/handlers/financial_category_event_handler.dart';
import '../../application/sync/handlers/financial_entry_event_handler.dart';
import '../../application/sync/payloads/abono_cliente_registrado_payload.dart';
import '../../application/sync/payloads/categoria_financiera_creada_payload.dart';
import '../../application/sync/payloads/movimiento_financiero_registrado_payload.dart';
import '../../application/sync/projections/customer_credit_store.dart';
import '../../data/local/drift/drift_customer_credit_store.dart';
import '../../data/repositories/customer_account_repository_impl.dart';
import '../../domain/repositories/customer_account_repository.dart';
import '../../application/commands/clientes/cliente_command_service.dart';
import '../../application/sync/handlers/cliente_event_handler.dart';
import '../../application/sync/payloads/cliente_creado_payload.dart';
import '../../application/sync/payloads/cliente_actualizado_payload.dart';
import '../../application/sync/projections/cliente_projection_store.dart';
import '../../domain/repositories/confirmed_sale_repository.dart';
import '../../data/repositories/confirmed_sale_repository_impl.dart';
import '../../application/commands/ventas/venta_command_service.dart';
import '../../application/sync/projections/confirmed_sale_store.dart';
import '../../application/sync/handlers/venta_confirmada_event_handler.dart';
import '../../application/sync/payloads/venta_confirmada_payload.dart';
import '../../data/local/drift/drift_confirmed_sale_store.dart';
import 'package:get_it/get_it.dart';

import '../../application/backup/file_backup_service.dart';
import '../../application/backup/backup_file_access.dart';
import '../../application/backup/backup_file_codec.dart';
import '../../application/backup/backup_scheduler.dart';
import '../../application/backup/backup_service.dart';
import '../../application/backup/backup_store.dart';
import '../../application/commands/categorias/categoria_command_service.dart';
import '../../application/commands/espacios/espacio_command_service.dart';
import '../../application/commands/inventario/inventory_command_service.dart';
import '../../application/commands/local_command_context.dart';
import '../../application/commands/articulos/producto_command_service.dart';
import '../../application/commands/ventas/venta_borrador_command_service.dart';
import '../../application/config/app_config.dart';
import '../../application/config/app_config_controller.dart';
import '../../application/config/app_config_store.dart';
import '../../application/sync/categoria_conflict_projection_restorer.dart';
import '../../application/sync/categoria_eliminada_conflict_projection_restorer.dart';
import '../../application/sync/categoria_movida_conflict_projection_restorer.dart';
import '../../application/sync/device_wifi_connectivity.dart';
import '../../application/sync/event_processor.dart';
import '../../application/sync/handlers/categoria_event_handler.dart';
import '../../application/sync/handlers/categoria_event_registry.dart';
import '../../application/sync/handlers/espacio_event_handler.dart';
import '../../application/sync/handlers/espacio_event_registry.dart';
import '../../application/sync/handlers/inventory_event_handler.dart';
import '../../application/sync/handlers/inventory_event_registry.dart';
import '../../application/sync/handlers/producto_event_handler.dart';
import '../../application/sync/handlers/producto_event_registry.dart';
import '../../application/sync/handlers/venta_borrador_event_handler.dart';
import '../../application/sync/handlers/venta_borrador_actualizado_event_handler.dart';
import '../../application/sync/handlers/venta_borrador_eliminado_event_handler.dart';
import '../../application/sync/handlers/venta_borrador_limpiada_event_handler.dart';
import '../../application/sync/local_event_store.dart';
import '../../application/sync/payloads/producto_agregado_borrador_payload.dart';
import '../../application/sync/payloads/producto_actualizado_borrador_payload.dart';
import '../../application/sync/payloads/producto_eliminado_borrador_payload.dart';
import '../../application/sync/payloads/venta_borrador_limpiada_payload.dart';
import '../../application/sync/pending_event_revalidator.dart';
import '../../application/sync/projections/categoria_projection_store.dart';
import '../../application/sync/projections/espacio_projection_store.dart';
import '../../application/sync/projections/financial_category_projection_store.dart';
import '../../application/sync/projections/financial_entry_projection_store.dart';
import '../../application/sync/projections/inventory_projection_store.dart';
import '../../application/sync/projections/producto_projection_store.dart';
import '../../application/sync/projections/variant_inventory_memory_store.dart';
import '../../application/sync/projections/variant_inventory_tracking_store.dart';
import '../../application/sync/projections/sale_draft_projection_store.dart';
import '../../application/sync/remote_event_applier.dart';
import '../../application/sync/remote_event_preparer.dart';
import '../../application/sync/server_echo_acknowledger.dart';
import '../../application/sync/sync_availability_monitor.dart';
import '../../application/sync/sync_conflict_projection_cleaner.dart';
import '../../application/sync/sync_conflict_report_service.dart';
import '../../application/sync/sync_endpoint_config.dart';
import '../../application/sync/sync_health_service.dart';
import '../../application/sync/sync_orchestrator.dart';
import '../../application/sync/sync_persistence.dart';
import '../../application/sync/sync_preflight_service.dart';
import '../../application/sync/sync_pull_service.dart';
import '../../application/sync/sync_push_service.dart';
import '../../application/sync/sync_server_detection_config.dart';
import '../../application/sync/sync_socket_listener.dart';
import '../../application/sync/synced_event_history.dart';
import '../../application/sync/synced_event_store.dart';
import '../../data/local/drift/app_database.dart';
import '../../data/local/drift/drift_local_event_store.dart';
import '../../data/repositories/sale_draft_repository_impl.dart';
import '../../domain/repositories/sale_draft_repository.dart';
import '../../domain/repositories/unidad_inventario_repository.dart';

void registerApplicationDependencies(
  GetIt getIt, {
  required String deviceId,
  required AppConfig appConfig,
  required String? storedSyncBaseUrl,
  required bool requireWifiForServerDetection,
}) {
  getIt.registerLazySingleton<ReportsAccessService>(
    () => ReportsAccessService(store: getIt<ReportsAccessStore>()),
  );
  getIt.registerSingleton<SyncNetworkGate>(
    SyncNetworkGate(
      isServerSync: () => getIt<AppConfigController>().config.isServerSync,
    ),
  );
  if (!getIt.isRegistered<SyncInstallation>()) {
    getIt.registerSingleton<SyncInstallation>(
      SyncInstallation(null, persist: (_) async {}),
    );
  }
  getIt.registerLazySingleton<RecoveryPackageService>(
    () => RecoveryPackageService(),
  );
  getIt.registerLazySingleton<ScaleSessionService>(
    () => ScaleSessionService(getIt<ScaleGateway>()),
    dispose: (service) => service.dispose(),
  );
  getIt.registerLazySingleton<ScaleSettingsController>(
    () => ScaleSettingsController(
      getIt<ScaleSettingsStore>(),
      sessionService: () => getIt<ScaleSessionService>(),
    ),
    dispose: (controller) => controller.dispose(),
  );
  getIt.registerLazySingleton<PrinterSettingsController>(
    () => PrinterSettingsController(getIt<PrinterSettingsStore>()),
    dispose: (controller) => controller.dispose(),
  );
  getIt.registerLazySingleton<TicketPrintService>(
    () => TicketPrintService(
      getIt<PrinterGateway>(),
      encoder: getIt<TicketEncoder>(),
    ),
    dispose: (service) => service.dispose(),
  );
  getIt.registerSingleton<AppConfigController>(AppConfigController(appConfig));
  getIt.registerSingleton<LocalCommandContext>(
    LocalCommandContext(deviceId: deviceId, userId: appConfig.userId),
  );
  getIt.registerSingleton<SyncEndpointConfig>(
    SyncEndpointConfig(initialBaseUrl: _validSyncBaseUrl(storedSyncBaseUrl)),
  );
  getIt.registerSingleton<SyncServerDetectionConfig>(
    SyncServerDetectionConfig(
      requireWifiForServerDetection: requireWifiForServerDetection,
    ),
  );

  getIt.registerLazySingleton<SyncCapabilityStore>(
    () => SyncCapabilityFileStore(),
  );
  getIt.registerLazySingleton<SaleAdjustmentAvailability>(
    () => SaleAdjustmentAvailability(
      config: getIt<AppConfigController>(),
      endpoint: getIt<SyncEndpointConfig>(),
      store: getIt<SyncCapabilityStore>(),
      health: () => getIt<SyncHealthService>(),
    ),
  );
  getIt.registerLazySingleton<DeviceNamesRuntime>(
    () => DeviceNamesRuntime(
      service: getIt<DeviceNamesService>(),
      directory: getIt<DeviceDirectoryRepository>(),
      adoptions: getIt<DeviceAdoptionRepository>(),
      transport: HttpDeviceNamesTransport(getIt<SyncNetworkGate>()),
      config: getIt<AppConfigController>(),
      endpoint: getIt<SyncEndpointConfig>(),
      installation: getIt<SyncInstallation>(),
      gate: getIt<SyncNetworkGate>(),
      capabilities: getIt<SyncCapabilityStore>(),
    ),
    dispose: (runtime) => runtime.dispose(),
  );
  getIt.registerLazySingleton<DeviceNamesResolver>(
    () => DeviceNamesResolver(
      service: getIt<DeviceNamesService>(),
      directory: getIt<DeviceDirectoryRepository>(),
      runtime: getIt<DeviceNamesRuntime>(),
    ),
    dispose: (resolver) => resolver.dispose(),
  );
  getIt.registerLazySingleton<SyncHealthService>(
    () => SyncHealthService(
      client: GuardedSyncClient(
        getIt<SyncNetworkGate>(),
        http.Client(),
        installation: getIt<SyncInstallation>(),
      ),
      endpointConfig: getIt<SyncEndpointConfig>(),
      capabilityStore: getIt<SyncCapabilityStore>(),
      onObserved: (endpoint, revision, health) =>
          getIt<DeviceNamesRuntime>().observeHealth(endpoint, revision, health),
    ),
  );
  getIt.registerLazySingleton<ProveedorCreadoEventHandler>(
    () => ProveedorCreadoEventHandler(getIt<ProveedorProjectionStore>()),
  );
  getIt.registerLazySingleton<ProveedorActualizadoEventHandler>(
    () => ProveedorActualizadoEventHandler(getIt<ProveedorProjectionStore>()),
  );
  getIt.registerLazySingleton<ProveedorCommandService>(
    () => ProveedorCommandService(
      history: getIt<SyncedEventHistory>(),
      projectionStore: getIt<ProveedorProjectionStore>(),
      eventStore: getIt<LocalEventStore>(),
      commandContext: getIt<LocalCommandContext>(),
      config: getIt<AppConfigController>(),
    ),
  );
  getIt.registerLazySingleton<CustomerLoyaltyEventHandler>(
    () => CustomerLoyaltyEventHandler(
      getIt<CustomerLoyaltyStore>(),
      getIt<SaleDraftProjectionStore>(),
    ),
  );
  getIt.registerLazySingleton<CustomerLoyaltyCommandService>(
    () => CustomerLoyaltyCommandService(
      customerCommands: getIt<ClienteCommandService>(),
      store: getIt<CustomerLoyaltyStore>(),
      cards: getIt<CustomerCardStore>(),
      clientes: getIt<ClienteProjectionStore>(),
      drafts: getIt<SaleDraftProjectionStore>(),
      events: getIt<LocalEventStore>(),
      context: getIt<LocalCommandContext>(),
      availability: getIt<SupplierReplenishmentAvailability>(),
    ),
  );
  getIt.registerLazySingleton<CustomerCardEventHandler>(
    () => CustomerCardEventHandler(getIt<CustomerCardStore>()),
  );
  getIt.registerLazySingleton<CustomerCardReprintService>(
    () => CustomerCardReprintService(
      repository: getIt<CustomerCardRepository>(),
      renderer: getIt<CustomerCardRenderer>(),
    ),
  );
  getIt.registerLazySingleton<CustomerCardCommandService>(
    () => CustomerCardCommandService(
      store: getIt<CustomerCardStore>(),
      events: getIt<LocalEventStore>(),
      context: getIt<LocalCommandContext>(),
      availability: getIt<SupplierReplenishmentAvailability>(),
      history: getIt<SyncedEventHistory>(),
    ),
  );
  getIt.registerLazySingleton<SupplierOrderLayoutEventHandler>(
    () => SupplierOrderLayoutEventHandler(getIt<SupplierOrderLayoutStore>()),
  );
  getIt.registerLazySingleton<SupplierOrderLayoutCommandService>(
    () => SupplierOrderLayoutCommandService(
      store: getIt<SupplierOrderLayoutStore>(),
      events: getIt<LocalEventStore>(),
      context: getIt<LocalCommandContext>(),
      config: getIt<AppConfigController>(),
      history: getIt<SyncedEventHistory>(),
    ),
  );
  getIt.registerLazySingleton<SupplierOrderEventHandler>(
    () => SupplierOrderEventHandler(getIt<SupplierOrderProjectionStore>()),
  );
  getIt.registerLazySingleton<SupplierOrderCommandService>(
    () => SupplierOrderCommandService(
      store: getIt<SupplierOrderProjectionStore>(),
      events: getIt<LocalEventStore>(),
      context: getIt<LocalCommandContext>(),
      requireCompatible: () => getIt<SupplierReplenishmentAvailability>()
          .requireCompatible(capability: 'supplier_orders_v1'),
      requireReceiptsCompatible: () =>
          getIt<SupplierReplenishmentAvailability>().requireCompatible(
            capability: 'supplier_receipts_v1',
          ),
    ),
  );
  getIt.registerLazySingleton<ClienteEventHandler>(
    () => ClienteEventHandler(getIt<ClienteProjectionStore>()),
  );
  getIt.registerLazySingleton<ClienteCommandService>(
    () => ClienteCommandService(
      clienteProjectionStore: getIt<ClienteProjectionStore>(),
      eventStore: getIt<LocalEventStore>(),
      commandContext: getIt<LocalCommandContext>(),
    ),
  );
  getIt.registerLazySingleton<EspacioEventHandler>(
    () => EspacioEventHandler(getIt<EspacioProjectionStore>()),
  );
  getIt.registerLazySingleton<CategoriaEventHandler>(
    () => CategoriaEventHandler(
      getIt<CategoriaProjectionStore>(),
      getIt<ProductoProjectionStore>(),
    ),
  );
  getIt.registerLazySingleton<ProductoEventHandler>(
    () => ProductoEventHandler(
      getIt<ProductoProjectionStore>(),
      proveedorProjectionStore: getIt<ProveedorProjectionStore>(),
      variantInventoryMemoryStore: getIt<VariantInventoryMemoryStore>(),
      inventoryProjectionStore: getIt<InventoryProjectionStore>(),
    ),
  );
  getIt.registerLazySingleton<InventoryEventHandler>(
    () => InventoryEventHandler(
      getIt<InventoryProjectionStore>(),
      trackingStore: getIt<VariantInventoryTrackingStore>(),
      discardHandler: InventoryDiscardEventHandler(
        inventoryStore: getIt<InventoryProjectionStore>(),
        productStore: getIt<ProductoProjectionStore>(),
        trackingStore: getIt<VariantInventoryTrackingStore>(),
        history: getIt<SyncedEventHistory>(),
        policy: InventoryDiscardPolicy(
          trackingStore: getIt<VariantInventoryTrackingStore>(),
          memoryStore: getIt<VariantInventoryMemoryStore>(),
        ),
        isStandalone: () =>
            getIt<AppConfigController>().mode == AppMode.standalone,
      ),
    ),
  );
  getIt.registerLazySingleton<SaleDraftProjectionStore>(
    () => getIt<AppDatabase>().saleDao,
  );
  getIt.registerLazySingleton<SaleDraftRepository>(
    () => SaleDraftRepositoryImpl(
      saleDao: getIt<AppDatabase>().saleDao,
      userId: getIt<LocalCommandContext>().userId,
      deviceId: getIt<LocalCommandContext>().deviceId,
    ),
  );
  getIt.registerLazySingleton<VentaBorradorLimpiadaEventHandler>(
    () => VentaBorradorLimpiadaEventHandler(getIt<SaleDraftProjectionStore>()),
  );
  getIt.registerLazySingleton<QuotationRepository>(
    () => QuotationRepositoryImpl(
      dao: getIt<QuotationDao>(),
      validator: getIt<QuotationRecoveryValidator>(),
      userId: getIt<LocalCommandContext>().userId,
      deviceId: getIt<LocalCommandContext>().deviceId,
    ),
  );
  getIt.registerLazySingleton<CotizacionGuardadaEventHandler>(
    () => CotizacionGuardadaEventHandler(
      store: getIt<QuotationProjectionStore>(),
      drafts: getIt<SaleDraftProjectionStore>(),
    ),
  );
  getIt.registerLazySingleton<QuotationRecoveryValidator>(
    () => QuotationRecoveryValidator(
      products: getIt<ProductoProjectionStore>(),
      units: getIt<UnidadInventarioRepository>(),
    ),
  );
  getIt.registerLazySingleton<CotizacionRecuperadaEventHandler>(
    () => CotizacionRecuperadaEventHandler(
      store: getIt<QuotationProjectionStore>(),
      drafts: getIt<SaleDraftProjectionStore>(),
    ),
  );
  getIt.registerLazySingleton<CotizacionCommandService>(
    () => CotizacionCommandService(
      store: getIt<QuotationProjectionStore>(),
      drafts: getIt<SaleDraftProjectionStore>(),
      validator: getIt<QuotationRecoveryValidator>(),
      offerPricing: getIt<OfferPricingAvailability>(),
      events: getIt<LocalEventStore>(),
      context: getIt<LocalCommandContext>(),
    ),
  );
  getIt.registerLazySingleton<VentaBorradorEventHandler>(
    () => VentaBorradorEventHandler(getIt<SaleDraftProjectionStore>()),
  );
  getIt.registerLazySingleton<VentaBorradorActualizadoEventHandler>(
    () =>
        VentaBorradorActualizadoEventHandler(getIt<SaleDraftProjectionStore>()),
  );
  getIt.registerLazySingleton<VentaBorradorEliminadoEventHandler>(
    () => VentaBorradorEliminadoEventHandler(getIt<SaleDraftProjectionStore>()),
  );
  getIt.registerLazySingleton<TarifaVentaBorradorCambiadaEventHandler>(
    () => TarifaVentaBorradorCambiadaEventHandler(
      getIt<SaleDraftProjectionStore>(),
    ),
  );
  getIt.registerLazySingleton<PrecioLineaVentaBorradorCambiadoEventHandler>(
    () => PrecioLineaVentaBorradorCambiadoEventHandler(
      getIt<SaleDraftProjectionStore>(),
    ),
  );
  getIt.registerLazySingleton<LinePricingAvailability>(
    () => LinePricingAvailability(
      config: getIt<AppConfigController>(),
      endpoint: getIt<SyncEndpointConfig>(),
      store: getIt<SyncCapabilityStore>(),
    ),
  );
  getIt.registerLazySingleton<PrecioLineaVentaBorradorCommandService>(
    () => PrecioLineaVentaBorradorCommandService(
      store: getIt<SaleDraftProjectionStore>(),
      events: getIt<LocalEventStore>(),
      context: getIt<LocalCommandContext>(),
      availability: getIt<LinePricingAvailability>(),
    ),
  );
  getIt.registerLazySingleton<VentaBorradorCommandService>(
    () => VentaBorradorCommandService(
      store: getIt<SaleDraftProjectionStore>(),
      products: getIt<ProductoProjectionStore>(),
      units: getIt<UnidadInventarioRepository>(),
      events: getIt<LocalEventStore>(),
      context: getIt<LocalCommandContext>(),
      drafts: getIt<SaleDraftRepository>(),
      offerPricing: getIt<OfferPricingAvailability>(),
    ),
  );
  getIt.registerLazySingleton<CustomerCreditStore>(
    () => DriftCustomerCreditStore(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<CollectionRepository>(
    () => CollectionRepositoryImpl(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<CustomerAccountRepository>(
    () => CustomerAccountRepositoryImpl(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<CashEventHandler>(
    () => CashEventHandler(getIt<CashProjectionStore>()),
  );
  getIt.registerLazySingleton<SharedCashOnlineGateway>(
    () => HttpSharedCashOnlineGateway(
      client: GuardedSyncClient(
        getIt<SyncNetworkGate>(),
        http.Client(),
        installation: getIt<SyncInstallation>(),
      ),
      config: getIt<AppConfigController>(),
      endpoint: getIt<SyncEndpointConfig>(),
      persistence: getIt<SyncPersistence>(),
      push: getIt<SyncPushService>(),
      pull: getIt<SyncPullService>(),
    ),
  );
  getIt.registerLazySingleton<CajaCommandService>(
    () => CajaCommandService(
      sharedOnline: getIt<SharedCashOnlineGateway>(),
      store: getIt<CashProjectionStore>(),
      events: getIt<LocalEventStore>(),
      context: getIt<LocalCommandContext>(),
      config: getIt<AppConfigController>(),
    ),
  );
  getIt.registerLazySingleton<AccountBalanceBaselineEventHandler>(
    () => AccountBalanceBaselineEventHandler(
      getIt<AccountBalanceBaselineProjectionStore>(),
    ),
  );
  getIt.registerLazySingleton<CuentaCommandService>(
    () => CuentaCommandService(
      store: getIt<AccountBalanceBaselineProjectionStore>(),
      events: getIt<LocalEventStore>(),
      context: getIt<LocalCommandContext>(),
      config: getIt<AppConfigController>(),
    ),
  );
  getIt.registerLazySingleton<CreditoCommandService>(
    () => CreditoCommandService(
      cash: getIt<CajaCommandService>(),
      store: getIt<CustomerCreditStore>(),
      clientes: getIt<ClienteProjectionStore>(),
      events: getIt<LocalEventStore>(),
      context: getIt<LocalCommandContext>(),
    ),
  );
  getIt.registerLazySingleton<AbonoClienteEventHandler>(
    () => AbonoClienteEventHandler(
      getIt<CustomerCreditStore>(),
      cash: getIt<CashEventHandler>(),
    ),
  );
  getIt.registerLazySingleton<SaleReconciliationStore>(
    () => DriftSaleReconciliationStore(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<SaleReconciliationEventHandler>(
    () => SaleReconciliationEventHandler(
      store: getIt<SaleReconciliationStore>(),
      config: getIt<AppConfigController>(),
      availability: getIt<SaleAdjustmentAvailability>(),
    ),
  );
  getIt.registerLazySingleton<SaleReconciliationCommandService>(
    () => SaleReconciliationCommandService(
      store: getIt<SaleReconciliationStore>(),
      events: getIt<LocalEventStore>(),
      config: getIt<AppConfigController>(),
      context: getIt<LocalCommandContext>(),
      availability: getIt<SaleAdjustmentAvailability>(),
    ),
  );
  getIt.registerLazySingleton<SaleAdjustmentCommandService>(
    () => SaleAdjustmentCommandService(
      store: getIt<SaleAdjustmentStore>(),
      events: getIt<LocalEventStore>(),
      config: getIt<AppConfigController>(),
      context: getIt<LocalCommandContext>(),
      availability: getIt<SaleAdjustmentAvailability>(),
    ),
  );
  getIt.registerLazySingleton<SaleAdjustmentEventHandler>(
    () => SaleAdjustmentEventHandler(
      store: getIt<SaleAdjustmentStore>(),
      cash: getIt<CashProjectionStore>(),
      config: getIt<AppConfigController>(),
      availability: getIt<SaleAdjustmentAvailability>(),
    ),
  );
  getIt.registerLazySingleton<SaleAdjustmentStore>(
    () => DriftSaleAdjustmentStore(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<SaleAdjustmentRepository>(
    () => SaleAdjustmentRepositoryImpl(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<ConfirmedSaleStore>(
    () => DriftConfirmedSaleStore(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<ConfirmedSaleRepository>(
    () => ConfirmedSaleRepositoryImpl(
      getIt<ConfirmedSaleStore>(),
      adjustments: getIt<SaleAdjustmentRepository>(),
    ),
  );
  getIt.registerLazySingleton<VentaConfirmadaEventHandler>(
    () => VentaConfirmadaEventHandler(
      getIt<ConfirmedSaleStore>(),
      cash: getIt<CashEventHandler>(),
    ),
  );
  getIt.registerLazySingleton<CardPaymentAvailability>(
    () => CardPaymentAvailability(
      getIt<AppConfigController>(),
      getIt<SyncEndpointConfig>(),
      getIt<SyncCapabilityStore>(),
    ),
  );
  getIt.registerLazySingleton<CashRoundingAvailability>(
    () => CashRoundingAvailability(
      getIt<AppConfigController>(),
      getIt<SyncEndpointConfig>(),
      getIt<SyncCapabilityStore>(),
    ),
  );
  getIt.registerLazySingleton<VentaCommandService>(
    () => VentaCommandService(
      cardAvailability: getIt<CardPaymentAvailability>(),
      roundingAvailability: getIt<CashRoundingAvailability>(),
      loyalty: getIt<CustomerLoyaltyCommandService>(),
      cash: getIt<CajaCommandService>(),
      clientes: getIt<ClienteProjectionStore>(),
      drafts: getIt<SaleDraftProjectionStore>(),
      products: getIt<ProductoProjectionStore>(),
      inventory: getIt<InventoryProjectionStore>(),
      events: getIt<LocalEventStore>(),
      context: getIt<LocalCommandContext>(),
    ),
  );
  getIt.registerLazySingleton<FinancialCategoryEventHandler>(
    () => FinancialCategoryEventHandler(
      getIt<FinancialCategoryProjectionStore>(),
    ),
  );
  getIt.registerLazySingleton<FinancialEntryEventHandler>(
    () => FinancialEntryEventHandler(
      cash: getIt<CashEventHandler>(),
      getIt<FinancialEntryProjectionStore>(),
      getIt<FinancialCategoryProjectionStore>(),
    ),
  );
  getIt.registerLazySingleton<CategoriaFinancieraCommandService>(
    () => CategoriaFinancieraCommandService(
      store: getIt<FinancialCategoryProjectionStore>(),
      events: getIt<LocalEventStore>(),
      context: getIt<LocalCommandContext>(),
    ),
  );
  getIt.registerLazySingleton<MovimientoFinancieroCommandService>(
    () => MovimientoFinancieroCommandService(
      cash: getIt<CajaCommandService>(),
      store: getIt<FinancialEntryProjectionStore>(),
      categories: getIt<FinancialCategoryProjectionStore>(),
      events: getIt<LocalEventStore>(),
      context: getIt<LocalCommandContext>(),
    ),
  );
  getIt.registerLazySingleton<EventProcessor>(
    () => EventProcessor(
      handlers: {
        LoyaltyPointsRedeemedPayload.eventType:
            getIt<CustomerLoyaltyEventHandler>().apply,
        CustomerCardAssignedPayload.eventType:
            getIt<CustomerLoyaltyEventHandler>().apply,
        ClienteVentaBorradorSeleccionadoPayload.eventType:
            getIt<CustomerLoyaltyEventHandler>().apply,
        CustomerCardBatchIssuedPayload.eventType:
            getIt<CustomerCardEventHandler>().apply,
        LoyaltyProgramSavedPayload.eventType:
            getIt<CustomerCardEventHandler>().apply,
        SupplierOrderLayoutSavedPayload.eventType:
            getIt<SupplierOrderLayoutEventHandler>().apply,
        ProveedorCreadoPayload.eventType:
            getIt<ProveedorCreadoEventHandler>().apply,
        ProveedorActualizadoPayload.eventType:
            getIt<ProveedorActualizadoEventHandler>().apply,
        CotizacionRecuperadaPayload.eventType:
            getIt<CotizacionRecuperadaEventHandler>().apply,
        CotizacionGuardadaPayload.eventType:
            getIt<CotizacionGuardadaEventHandler>().apply,
        CajaCompartidaActualizadaPayload.eventType:
            getIt<CashEventHandler>().apply,
        CajaAbiertaPayload.eventType: getIt<CashEventHandler>().apply,
        CajaCerradaPayload.eventType: getIt<CashEventHandler>().apply,
        SaldoCuentaInicialDeclaradoPayload.eventType:
            getIt<AccountBalanceBaselineEventHandler>().apply,
        AbonoClienteRegistradoPayload.eventType:
            getIt<AbonoClienteEventHandler>().apply,
        for (final type in SupplierOrderOperation.eventTypes)
          type: getIt<SupplierOrderEventHandler>().apply,
        ClienteCreadoPayload.eventType: getIt<ClienteEventHandler>().apply,
        ClienteActualizadoPayload.eventType:
            getIt<ClienteEventHandler>().applyUpdate,
        OperacionVentaConciliadaPayload.eventType:
            getIt<SaleReconciliationEventHandler>().apply,
        VentaAnuladaPayload.eventType:
            getIt<SaleAdjustmentEventHandler>().apply,
        DevolucionVentaRegistradaPayload.eventType:
            getIt<SaleAdjustmentEventHandler>().apply,
        VentaConfirmadaPayload.eventType:
            getIt<VentaConfirmadaEventHandler>().apply,
        VentaBorradorLimpiadaPayload.eventType:
            getIt<VentaBorradorLimpiadaEventHandler>().apply,
        PrecioLineaVentaBorradorCambiadoPayload.eventType:
            getIt<PrecioLineaVentaBorradorCambiadoEventHandler>().apply,
        TarifaVentaBorradorCambiadaPayload.eventType:
            getIt<TarifaVentaBorradorCambiadaEventHandler>().apply,
        ProductoAgregadoBorradorPayload.eventType:
            getIt<VentaBorradorEventHandler>().apply,
        ProductoActualizadoBorradorPayload.eventType:
            getIt<VentaBorradorActualizadoEventHandler>().apply,
        ProductoEliminadoBorradorPayload.eventType:
            getIt<VentaBorradorEliminadoEventHandler>().apply,
        CategoriaFinancieraCreadaPayload.eventType:
            getIt<FinancialCategoryEventHandler>().apply,
        MovimientoFinancieroRegistradoPayload.eventType:
            getIt<FinancialEntryEventHandler>().apply,
        ...espacioEventHandlers(getIt<EspacioEventHandler>()),
        ...categoriaEventHandlers(getIt<CategoriaEventHandler>()),
        ...productoEventHandlers(getIt<ProductoEventHandler>()),
        ...inventoryEventHandlers(getIt<InventoryEventHandler>()),
      },
    ),
  );
  getIt.registerLazySingleton<ServerEchoAcknowledger>(
    () => ServerEchoAcknowledger(
      saleAdjustmentStore: getIt<SaleAdjustmentStore>(),
      saleReconciliationStore: getIt<SaleReconciliationStore>(),
      proveedorProjectionStore: getIt<ProveedorProjectionStore>(),
      variantInventoryMemoryStore: getIt<VariantInventoryMemoryStore>(),
      cashProjectionStore: getIt<CashProjectionStore>(),
      accountBalanceBaselineProjectionStore:
          getIt<AccountBalanceBaselineProjectionStore>(),
      customerCreditStore: getIt<CustomerCreditStore>(),
      supplierOrderLayoutStore: getIt<SupplierOrderLayoutStore>(),
      customerLoyaltyStore: getIt<CustomerLoyaltyStore>(),
      customerCardStore: getIt<CustomerCardStore>(),
      supplierOrderStore: getIt<SupplierOrderProjectionStore>(),
      clienteProjectionStore: getIt<ClienteProjectionStore>(),
      confirmedSaleStore: getIt<ConfirmedSaleStore>(),
      categoriaProjectionStore: getIt<CategoriaProjectionStore>(),
      productoProjectionStore: getIt<ProductoProjectionStore>(),
      inventoryProjectionStore: getIt<InventoryProjectionStore>(),
      financialCategoryProjectionStore:
          getIt<FinancialCategoryProjectionStore>(),
      financialEntryProjectionStore: getIt<FinancialEntryProjectionStore>(),
    ),
  );
  getIt.registerLazySingleton<CategoriaConflictProjectionRestorer>(
    () =>
        CategoriaConflictProjectionRestorer(getIt<CategoriaProjectionStore>()),
  );
  getIt.registerLazySingleton<CategoriaMovidaConflictProjectionRestorer>(
    () => CategoriaMovidaConflictProjectionRestorer(
      getIt<CategoriaProjectionStore>(),
    ),
  );
  getIt.registerLazySingleton<CategoriaEliminadaConflictProjectionRestorer>(
    () => CategoriaEliminadaConflictProjectionRestorer(
      getIt<CategoriaProjectionStore>(),
      getIt<ProductoProjectionStore>(),
    ),
  );
  getIt.registerLazySingleton<RemoteEventPreparer>(
    () => RemoteEventPreparer(
      syncPersistence: getIt<SyncPersistence>(),
      categoriaEliminadaConflictProjectionRestorer:
          getIt<CategoriaEliminadaConflictProjectionRestorer>(),
      conflictProjectionCleaner: getIt<SyncConflictProjectionCleaner>(),
    ),
  );
  getIt.registerLazySingleton<RemoteEventApplier>(
    () => RemoteEventApplier(
      eventStore: getIt<SyncedEventStore>(),
      eventProcessor: getIt<EventProcessor>(),
      serverEchoAcknowledger: getIt<ServerEchoAcknowledger>(),
      remoteEventPreparer: getIt<RemoteEventPreparer>(),
    ),
  );
  getIt.registerLazySingleton<PendingEventRevalidator>(
    () => PendingEventRevalidator(
      proveedorProjectionStore: getIt<ProveedorProjectionStore>(),
      cashProjectionStore: getIt<CashProjectionStore>(),
      accountBalanceBaselineProjectionStore:
          getIt<AccountBalanceBaselineProjectionStore>(),
      supplierOrderLayoutStore: getIt<SupplierOrderLayoutStore>(),
      customerCardStore: getIt<CustomerCardStore>(),
      supplierOrderStore: getIt<SupplierOrderProjectionStore>(),
      clienteProjectionStore: getIt<ClienteProjectionStore>(),
      syncPersistence: getIt<SyncPersistence>(),
      syncedEventHistory: getIt<SyncedEventHistory>(),
      espacioProjectionStore: getIt<EspacioProjectionStore>(),
      categoriaProjectionStore: getIt<CategoriaProjectionStore>(),
      productoProjectionStore: getIt<ProductoProjectionStore>(),
      inventoryProjectionStore: getIt<InventoryProjectionStore>(),
      financialCategoryProjectionStore:
          getIt<FinancialCategoryProjectionStore>(),
      categoriaConflictProjectionRestorer:
          getIt<CategoriaConflictProjectionRestorer>(),
      categoriaMovidaConflictProjectionRestorer:
          getIt<CategoriaMovidaConflictProjectionRestorer>(),
      categoriaEliminadaConflictProjectionRestorer:
          getIt<CategoriaEliminadaConflictProjectionRestorer>(),
      inventoryTrackingStore: getIt<VariantInventoryTrackingStore>(),
    ),
  );
  getIt.registerLazySingleton<SyncConflictProjectionCleaner>(
    () => SyncConflictProjectionCleaner(
      proveedorProjectionStore: getIt<ProveedorProjectionStore>(),
      supplierOrderLayoutStore: getIt<SupplierOrderLayoutStore>(),
      customerLoyaltyStore: getIt<CustomerLoyaltyStore>(),
      customerCardStore: getIt<CustomerCardStore>(),
      supplierOrderStore: getIt<SupplierOrderProjectionStore>(),
      clienteProjectionStore: getIt<ClienteProjectionStore>(),
      espacioProjectionStore: getIt<EspacioProjectionStore>(),
      categoriaProjectionStore: getIt<CategoriaProjectionStore>(),
      productoProjectionStore: getIt<ProductoProjectionStore>(),
      inventoryProjectionStore: getIt<InventoryProjectionStore>(),
      categoriaConflictProjectionRestorer:
          getIt<CategoriaConflictProjectionRestorer>(),
      categoriaMovidaConflictProjectionRestorer:
          getIt<CategoriaMovidaConflictProjectionRestorer>(),
      categoriaEliminadaConflictProjectionRestorer:
          getIt<CategoriaEliminadaConflictProjectionRestorer>(),
    ),
  );
  getIt.registerLazySingleton<LocalEventStore>(
    () => DriftLocalEventStore(
      db: getIt<AppDatabase>(),
      eventDao: getIt<EventDao>(),
      eventRefDao: getIt<EventRefDao>(),
      eventProcessor: getIt<EventProcessor>(),
      appConfigController: getIt<AppConfigController>(),
    ),
  );
  getIt.registerLazySingleton<SyncPushService>(
    () => SyncPushService(
      client: GuardedSyncClient(
        getIt<SyncNetworkGate>(),
        http.Client(),
        installation: getIt<SyncInstallation>(),
      ),
      syncPersistence: getIt<SyncPersistence>(),
      endpointConfig: getIt<SyncEndpointConfig>(),
      conflictProjectionCleaner: getIt<SyncConflictProjectionCleaner>(),
      capabilityStore: getIt<SyncCapabilityStore>(),
    ),
  );
  getIt.registerLazySingleton<SyncConflictReportService>(
    () => SyncConflictReportService(
      client: GuardedSyncClient(
        getIt<SyncNetworkGate>(),
        http.Client(),
        installation: getIt<SyncInstallation>(),
      ),
      syncPersistence: getIt<SyncPersistence>(),
      endpointConfig: getIt<SyncEndpointConfig>(),
    ),
  );
  getIt.registerLazySingleton<SyncPullService>(
    () => SyncPullService(
      client: GuardedSyncClient(
        getIt<SyncNetworkGate>(),
        http.Client(),
        installation: getIt<SyncInstallation>(),
      ),
      syncPersistence: getIt<SyncPersistence>(),
      remoteEventApplier: getIt<RemoteEventApplier>(),
      endpointConfig: getIt<SyncEndpointConfig>(),
      commandContext: getIt<LocalCommandContext>(),
    ),
  );
  getIt.registerLazySingleton<SyncPreflightService>(
    () => SyncPreflightService(
      client: GuardedSyncClient(
        getIt<SyncNetworkGate>(),
        http.Client(),
        installation: getIt<SyncInstallation>(),
      ),
      syncPersistence: getIt<SyncPersistence>(),
      endpointConfig: getIt<SyncEndpointConfig>(),
      commandContext: getIt<LocalCommandContext>(),
      remoteEventApplier: getIt<RemoteEventApplier>(),
      pendingEventRevalidator: getIt<PendingEventRevalidator>(),
    ),
  );
  getIt.registerLazySingleton<SyncSocketListener>(
    () => SyncSocketListener(
      authentication: () {
        final headers = getIt<SyncInstallation>().headers;
        return headers.isEmpty
            ? const {}
            : {
                'protocol': '2',
                'server_instance_id': headers['X-POS-Server'],
                'generation_id': headers['X-POS-Generation'],
                'device_id': headers['X-POS-Device'],
                'token':
                    (getIt<SyncInstallation>().value!['binding']
                        as Map)['token'],
              };
      },
      allowsNetwork: () =>
          getIt<SyncNetworkGate>().allowsNetwork &&
          !getIt<SyncInstallation>().needsPull,
      endpointConfig: getIt<SyncEndpointConfig>(),
      commandContext: getIt<LocalCommandContext>(),
      syncPersistence: getIt<SyncPersistence>(),
    ),
  );
  getIt.registerLazySingleton<SyncActivity>(() => SyncActivity());
  getIt.registerLazySingleton<SyncStatusController>(
    () => SyncStatusController(
      store: DriftSyncStatusStore(getIt<AppDatabase>()),
      activity: getIt<SyncActivity>(),
      monitor: getIt<SyncAvailabilityMonitor>(),
    ),
    dispose: (controller) => controller.dispose(),
  );
  getIt.registerLazySingleton<SyncOrchestrator>(
    () => SyncOrchestrator(
      activity: getIt<SyncActivity>(),
      healthService: getIt<SyncHealthService>(),
      preflightService: getIt<SyncPreflightService>(),
      conflictReportService: getIt<SyncConflictReportService>(),
      pullService: getIt<SyncPullService>(),
      pushService: getIt<SyncPushService>(),
      socketListener: getIt<SyncSocketListener>(),
    ),
  );
  getIt.registerLazySingleton<SyncAvailabilityMonitor>(
    () => SyncAvailabilityMonitor(
      syncPersistence: getIt<SyncPersistence>(),
      healthService: getIt<SyncHealthService>(),
      orchestrator: getIt<SyncOrchestrator>(),
      serverDetectionConfig: getIt<SyncServerDetectionConfig>(),
      wifiConnectivity: getIt<DeviceWifiConnectivity>(),
    ),
  );
  getIt.registerLazySingleton<BackupService>(
    () => BackupService(
      deviceId: deviceId,
      appConfigController: getIt<AppConfigController>(),
      appConfigStore: getIt<AppConfigStore>(),
      backupStore: getIt<BackupStore>(),
      stateReader: getIt<DatabaseStateReader>(),
      snapshotService: getIt<DatabaseSnapshotService>(),
      restoreService: getIt<DatabaseRestoreService>(),
    ),
  );
  getIt.registerLazySingleton<FileBackupService>(
    () => FileBackupService(
      deviceId: deviceId,
      configController: getIt<AppConfigController>(),
      configStore: getIt<AppConfigStore>(),
      snapshotService: getIt<DatabaseSnapshotService>(),
      restoreService: getIt<DatabaseRestoreService>(),
      codec: getIt<BackupFileCodec>(),
      files: getIt<BackupFileAccess>(),
    ),
  );
  getIt.registerLazySingleton<BackupScheduler>(
    () => BackupScheduler(
      appConfigController: getIt<AppConfigController>(),
      backupService: getIt<BackupService>(),
    ),
  );

  getIt.registerLazySingleton<EspacioCommandService>(
    () => EspacioCommandService(
      eventStore: getIt<LocalEventStore>(),
      commandContext: getIt<LocalCommandContext>(),
    ),
  );
  getIt.registerLazySingleton<CategoriaCommandService>(
    () => CategoriaCommandService(
      eventStore: getIt<LocalEventStore>(),
      commandContext: getIt<LocalCommandContext>(),
      categoriaProjectionStore: getIt<CategoriaProjectionStore>(),
      productoProjectionStore: getIt<ProductoProjectionStore>(),
    ),
  );
  getIt.registerLazySingleton<SupplierReplenishmentAvailability>(
    () => SupplierReplenishmentAvailability(
      config: getIt<AppConfigController>(),
      endpoint: getIt<SyncEndpointConfig>(),
      store: getIt<SyncCapabilityStore>(),
    ),
  );
  getIt.registerLazySingleton<OfferPricingAvailability>(
    () => OfferPricingAvailability(
      config: getIt<AppConfigController>(),
      endpoint: getIt<SyncEndpointConfig>(),
      store: getIt<SyncCapabilityStore>(),
    ),
  );
  getIt.registerLazySingleton<BarcodePrintCatalog>(
    () => DriftBarcodePrintCatalog(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<BarcodePrintRenderer>(() => BarcodeCatalogPdf());
  getIt.registerLazySingleton<BarcodePrintOutput>(
    () => SystemBarcodePrintOutput(),
  );
  getIt.registerLazySingleton<BarcodeProvenanceStore>(
    () => DriftBarcodeProvenanceStore(
      getIt<AppDatabase>(),
      requireReassignment: () =>
          getIt<SupplierReplenishmentAvailability>().requireCompatible(
            capability: 'barcode_reassignment_v1',
            operation: 'reasignar códigos de variantes inactivas',
          ),
    ),
  );
  getIt.registerLazySingleton<BarcodeGenerationService>(
    () => BarcodeGenerationService(
      config: getIt<AppConfigController>(),
      connectivity: getIt<DeviceWifiConnectivity>(),
      knownOffline: () =>
          getIt<SyncStatusController>().availability.status ==
          SyncAvailabilityStatus.unavailable,
      store: DriftBarcodeAllocationStore(
        db: getIt<AppDatabase>(),
        installationId: getIt<LocalCommandContext>().deviceId,
        fence: BarcodeConsumptionFence.forApp(),
      ),
      remote: HttpBarcodeReservationGateway(
        endpoint: getIt<SyncEndpointConfig>(),
        installationId: getIt<LocalCommandContext>().deviceId,
        client: GuardedSyncClient(
          getIt<SyncNetworkGate>(),
          http.Client(),
          installation: getIt<SyncInstallation>(),
        ),
      ),
    ),
    dispose: (service) => service.dispose(),
  );
  getIt.registerLazySingleton<ProductoCommandService>(
    () => ProductoCommandService(
      barcodeProvenance: getIt<BarcodeProvenanceStore>(),
      requireReplenishment: () =>
          getIt<SupplierReplenishmentAvailability>().requireCompatible(),
      requireOfferPricing: () =>
          getIt<OfferPricingAvailability>().requireCompatible(),
      proveedorProjectionStore: getIt<ProveedorProjectionStore>(),
      productoProjectionStore: getIt<ProductoProjectionStore>(),
      eventStore: getIt<LocalEventStore>(),
      commandContext: getIt<LocalCommandContext>(),
      categoriaProjectionStore: getIt<CategoriaProjectionStore>(),
      syncedEventHistory: getIt<SyncedEventHistory>(),
      unidadInventarioRepository: getIt<UnidadInventarioRepository>(),
      inventoryProjectionStore: getIt<InventoryProjectionStore>(),
      variantInventoryMemoryStore: getIt<VariantInventoryMemoryStore>(),
      variantInventoryTrackingStore: getIt<VariantInventoryTrackingStore>(),
    ),
  );
  getIt.registerLazySingleton<CatalogoEdicionMasiva>(
    () => DriftCatalogoEdicionMasiva(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<EdicionMasivaCommandService>(
    () => EdicionMasivaCommandService(
      DriftDiarioEdicionMasiva(
        requireReplenishment: () =>
            getIt<SupplierReplenishmentAvailability>().requireCompatible(),
        requireOfferPricing: () =>
            getIt<OfferPricingAvailability>().requireCompatible(),
        db: getIt<AppDatabase>(),
        config: getIt<AppConfigController>(),
        context: getIt<LocalCommandContext>(),
      ),
    ),
  );
  getIt.registerLazySingleton<ArticuloImportBatchService>(
    () => ArticuloImportBatchService(
      productoCommandService: getIt<ProductoCommandService>(),
      barcodeGenerationService: getIt<BarcodeGenerationService>(),
      unidadInventarioRepository: getIt<UnidadInventarioRepository>(),
    ),
  );
  getIt.registerLazySingleton<InventoryCommandService>(
    () => InventoryCommandService(
      eventStore: getIt<LocalEventStore>(),
      commandContext: getIt<LocalCommandContext>(),
      inventoryProjectionStore: getIt<InventoryProjectionStore>(),
      trackingStore: getIt<VariantInventoryTrackingStore>(),
    ),
  );
}

String _validSyncBaseUrl(String? storedBaseUrl) {
  if (storedBaseUrl == null) return SyncEndpointConfig.defaultBaseUrl;

  try {
    return SyncEndpointConfig.normalizeBaseUrl(storedBaseUrl);
  } on FormatException {
    return SyncEndpointConfig.defaultBaseUrl;
  }
}
