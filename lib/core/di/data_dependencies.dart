import '../../application/device_names/device_information.dart';
import '../../application/device_names/device_names_repository.dart';
import '../../application/device_names/device_directory_repository.dart';
import '../../application/device_names/device_adoption_repository.dart';
import '../../application/device_names/device_names_service.dart';
import '../../data/device_names/plugin_device_information.dart';
import '../../data/local/device_names/file_device_names_repository.dart';
import '../../data/local/device_names/file_device_directory_repository.dart';
import '../../data/local/device_names/file_device_adoption_repository.dart';
import '../../domain/repositories/cash_cut_report_repository.dart';
import '../../domain/repositories/confirmed_sale_repository.dart';
import '../../data/repositories/cash_cut_report_repository_impl.dart';
import '../../data/repositories/loyalty_overview_repository_impl.dart';
import '../../domain/repositories/loyalty_overview_repository.dart';
import '../../application/sync/projections/customer_loyalty_store.dart';
import '../../data/local/drift/drift_customer_loyalty_store.dart';
import '../../domain/repositories/customer_card_repository.dart';
import '../../data/repositories/drift_customer_card_repository.dart';
import '../../application/commands/local_command_context.dart';
import '../../application/customer_cards/customer_card_documents.dart';
import '../../application/customer_cards/customer_card_renderer.dart';
import '../../data/local/customer_cards/customer_card_pdf.dart';
import '../../data/local/customer_cards/drift_customer_card_documents.dart';
import '../../application/sync/projections/customer_card_store.dart';
import '../../data/local/drift/drift_customer_card_store.dart';
import '../../application/sync/projections/supplier_order_layout_store.dart';
import '../../data/local/drift/drift_supplier_order_layout_store.dart';
import '../../application/recovery/recovery_admin_client.dart';
import '../../application/recovery/server_activity_client.dart';
import '../../data/local/recovery/http_recovery_admin_client.dart';
import '../../application/proveedores/supplier_order_reader.dart';
import '../../application/sync/projections/supplier_order_projection_store.dart';
import '../../data/local/drift/drift_supplier_order_store.dart';
import '../../domain/repositories/supplier_order_repository.dart';
import '../../data/repositories/drift_supplier_order_repository.dart';
import '../../application/recovery/empty_device_enrollment.dart';
import '../../application/sync/sync_network_gate.dart';
import '../../data/local/recovery/drift_empty_device_enrollment.dart';
import '../../data/local/recovery/http_connection_attempts.dart';
import '../../application/sync/sync_installation.dart';
import '../../application/recovery/recovery_source_binder.dart';
import '../../data/local/recovery/drift_recovery_source_binder.dart';
import '../../data/local/recovery/sync_installation_file_store.dart';
import '../../application/config/app_config_controller.dart';
import 'dart:io';
import '../../application/reports/reports_access_store.dart';
import '../../data/local/reports/reports_access_file_store.dart';
import '../../data/local/recovery/sqlite_recovery_snapshot.dart';
import '../../data/local/recovery/http_recovery_transport.dart';
import 'package:path_provider/path_provider.dart';
import '../../application/recovery/recovery_readiness_service.dart';
import '../../application/recovery/recovery_destination_inspector.dart';
import '../../data/local/recovery/http_recovery_destination_inspector.dart';
import '../../application/recovery/recovery_snapshot_source.dart';
import '../../data/local/recovery/drift_recovery_snapshot_source.dart';
import '../../application/weighing/scale_gateway.dart';
import '../../application/weighing/scale_settings_store.dart';
import '../../data/local/weighing/scale_settings_file_store.dart';
import '../../data/weighing/windows_scale_gateway.dart';
import '../../application/import/articulo_import_catalog_reader.dart';
import '../../application/import/articulo_import_preparation_service.dart';
import '../../data/local/import/drift_articulo_import_catalog_reader.dart';
import '../../application/printing/printer_gateway.dart';
import '../../application/printing/ticket_encoder.dart';
import '../../data/printing/esc_pos_ticket_encoder.dart';
import '../../application/printing/printer_settings_store.dart';
import '../../data/local/printing/printer_settings_file_store.dart';
import '../../data/printing/printer_gateway_factory.dart';
import '../../application/sync/projections/proveedor_projection_store.dart';
import '../../data/local/drift/drift_proveedor_projection_store.dart';
import '../../data/repositories/proveedor_repository_impl.dart';
import '../../domain/repositories/proveedor_repository.dart';
import '../../domain/repositories/cash_repository.dart';
import '../../data/repositories/cash_repository_impl.dart';
import '../../application/sync/projections/cash_projection_store.dart';
import '../../data/local/drift/drift_cash_projection_store.dart';
import '../../application/sync/projections/account_balance_baseline_projection_store.dart';
import '../../data/local/drift/drift_account_balance_baseline_projection_store.dart';
import '../../data/repositories/account_balance_baseline_repository_impl.dart';
import '../../domain/repositories/account_balance_baseline_repository.dart';
import '../../application/sync/projections/cliente_projection_store.dart';
import '../../data/local/drift/drift_cliente_projection_store.dart';
import '../../data/repositories/cliente_repository_impl.dart';
import '../../data/repositories/cliente_resumen_repository_impl.dart';
import '../../domain/repositories/cliente_repository.dart';
import '../../domain/repositories/cliente_resumen_repository.dart';
import 'package:get_it/get_it.dart';

import '../../application/config/app_config.dart';
import '../../application/config/app_config_store.dart';
import '../../application/export/articulo_catalog_export_service.dart';
import '../../application/import/articulo_catalog_import_service.dart';
import '../../application/identity/device_identity_provider.dart';
import '../../application/backup/backup_service.dart';
import '../../application/backup/backup_store.dart';
import '../../application/sync/device_wifi_connectivity.dart';
import '../../application/sync/projections/categoria_projection_store.dart';
import '../../application/sync/projections/espacio_projection_store.dart';
import '../../application/sync/projections/financial_category_projection_store.dart';
import '../../application/sync/projections/financial_entry_projection_store.dart';
import '../../application/sync/projections/inventory_projection_store.dart';
import '../../application/sync/projections/producto_projection_store.dart';
import '../../application/sync/sync_detection_settings_store.dart';
import '../../application/sync/sync_endpoint_store.dart';
import '../../application/sync/sync_persistence.dart';
import '../../application/sync/synced_event_history.dart';
import '../../application/sync/synced_event_store.dart';
import '../../data/local/config/app_config_file_store.dart';
import '../../data/local/export/drift_articulo_catalog_export_service.dart';
import '../../data/local/import/articulo_import_csv.dart';
import '../../data/google_drive/google_drive_auth_service.dart';
import '../../application/backup/backup_file_access.dart';
import '../../application/backup/backup_file_codec.dart';
import '../../data/local/backup/system_backup_file_access.dart';
import '../../data/local/backup/zip_backup_file_codec.dart';
import '../../data/google_drive/google_drive_backup_store.dart';
import '../../data/local/backup/database_restore_service.dart';
import '../../data/local/backup/database_snapshot_service.dart';
import '../../data/local/backup/database_state_reader.dart';
import '../../data/local/drift/app_database.dart';
import '../../data/local/drift/drift_categoria_projection_store.dart';
import '../../data/local/drift/drift_espacio_projection_store.dart';
import '../../data/local/drift/drift_financial_category_projection_store.dart';
import '../../data/local/drift/drift_financial_entry_projection_store.dart';
import '../../data/local/drift/drift_inventory_projection_store.dart';
import '../../data/local/drift/drift_producto_projection_store.dart';
import '../../application/sync/projections/variant_inventory_memory_store.dart';
import '../../data/local/drift/drift_variant_inventory_memory_store.dart';
import '../../application/sync/projections/variant_inventory_tracking_store.dart';
import '../../data/local/drift/drift_variant_inventory_tracking_store.dart';
import '../../data/local/drift/drift_sync_persistence.dart';
import '../../data/local/drift/drift_synced_event_store.dart';
import '../../data/local/identity/device_identity_file_store.dart';
import '../../data/local/sync/connectivity_plus_wifi_connectivity.dart';
import '../../data/local/sync/sync_detection_settings_file_store.dart';
import '../../data/local/sync/sync_endpoint_file_store.dart';
import '../../data/repositories/categoria_repository_impl.dart';
import '../../data/repositories/espacio_repository_impl.dart';
import '../../data/repositories/financial_category_repository_impl.dart';
import '../../data/repositories/financial_entry_repository_impl.dart';
import '../../data/repositories/transfer_summary_repository_impl.dart';
import '../../domain/repositories/transfer_summary_repository.dart';
import '../../data/repositories/recurso_inventario_repository_impl.dart';
import '../../data/repositories/unidad_inventario_repository_impl.dart';
import '../../data/repositories/producto_repository_impl.dart';
import '../../data/repositories/margen_promedio_repository_impl.dart';
import '../../domain/repositories/categoria_repository.dart';
import '../../domain/repositories/espacio_repository.dart';
import '../../domain/repositories/financial_category_repository.dart';
import '../../domain/repositories/financial_entry_repository.dart';
import '../../domain/repositories/margen_promedio_repository.dart';
import '../../domain/repositories/recurso_inventario_repository.dart';
import '../../domain/repositories/unidad_inventario_repository.dart';
import '../../domain/repositories/producto_repository.dart';
import '../../application/sync/projections/quotation_projection_store.dart';

class DataDependencyBootstrap {
  const DataDependencyBootstrap({
    required this.deviceId,
    required this.appConfig,
    required this.storedSyncBaseUrl,
    required this.requireWifiForServerDetection,
  });

  final String deviceId;
  final AppConfig appConfig;
  final String? storedSyncBaseUrl;
  final bool requireWifiForServerDetection;
}

Future<DataDependencyBootstrap> registerDataDependencies(GetIt getIt) async {
  getIt.registerLazySingleton<ReportsAccessStore>(
    () => ReportsAccessFileStore(),
  );
  getIt.registerLazySingleton<ScaleGateway>(
    () => WindowsScaleGateway(),
    dispose: (gateway) => gateway.close(),
  );
  getIt.registerLazySingleton<ScaleSettingsStore>(
    () => ScaleSettingsFileStore(),
  );
  getIt.registerLazySingleton<TicketEncoder>(() => const EscPosTicketEncoder());
  getIt.registerLazySingleton<PrinterSettingsStore>(
    () => PrinterSettingsFileStore(),
  );
  getIt.registerLazySingleton<PrinterGateway>(
    () => createPrinterGateway(),
    dispose: (gateway) => gateway.close(),
  );
  final appConfigStore = AppConfigFileStore();
  final deviceIdentityProvider = DeviceIdentityFileStore();
  final syncEndpointStore = SyncEndpointFileStore();
  final syncDetectionSettingsStore = SyncDetectionSettingsFileStore();
  var appConfig = await appConfigStore.readConfig();
  final recoveryDirectory = Directory(
    '${(await getApplicationSupportDirectory()).path}/server-recovery',
  );
  final connections = HttpConnectionAttempts(
    Directory('${recoveryDirectory.path}/connection-attempts'),
  );
  final database = AppDatabase();
  await DriftRecoverySourceBinder.recover(database, recoveryDirectory);
  final installationStore = SyncInstallationFileStore(recoveryDirectory);
  final installation = await installationStore.read();
  final state =
      (await database
              .customSelect(
                'SELECT * FROM recovery_local_state WHERE singleton=1',
              )
              .getSingle())
          .data;
  if (installation == null && state['dataset_id'] != null) {
    throw StateError(
      'La base tiene un dataset sin instalación recuperable. Se conserva para revisión.',
    );
  }
  if (installation != null) {
    final binding = installation['binding'] as Map;
    if (state['dataset_id'] != binding['dataset_id'] ||
        state['generation_id'] != binding['generation_id'] ||
        state['server_instance_id'] != binding['server_instance_id']) {
      throw StateError(
        'La identidad instalada no corresponde a esta base. Se conserva para revisión.',
      );
    }
  }
  final setup = installation?['setup_config'];
  if (!appConfig.setupCompleted && setup is Map) {
    appConfig = AppConfig.fromJson(Map<String, Object?>.from(setup));
    await appConfigStore.saveConfig(appConfig);
  }
  final deviceId =
      (installation?['binding'] as Map?)?['device_id'] as String? ??
      await deviceIdentityProvider.getDeviceId();
  // Private installation files remain outside the commercial DB/ZIP and recovery snapshot.
  final namesDirectory = await getApplicationSupportDirectory();
  final localDeviceId = await deviceIdentityProvider.getDeviceId();
  getIt.registerLazySingleton<DeviceInformation>(
    () => PluginDeviceInformation(),
  );
  getIt.registerLazySingleton<DeviceNamesRepository>(
    () => FileDeviceNamesRepository(namesDirectory),
  );
  getIt.registerLazySingleton<DeviceDirectoryRepository>(
    () => FileDeviceDirectoryRepository(namesDirectory),
  );
  getIt.registerLazySingleton<DeviceAdoptionRepository>(
    () => FileDeviceAdoptionRepository(namesDirectory),
  );
  getIt.registerLazySingleton<DeviceNamesService>(
    () => DeviceNamesService(
      repository: getIt<DeviceNamesRepository>(),
      information: getIt<DeviceInformation>(),
      localDeviceId: localDeviceId,
      isServerSync: () => getIt<AppConfigController>().config.isServerSync,
    ),
    dispose: (service) => service.dispose(),
  );
  final storedSyncBaseUrl =
      installation?['endpoint'] as String? ??
      await syncEndpointStore.readBaseUrl();
  getIt.registerSingleton<SyncInstallation>(
    SyncInstallation(installation, persist: installationStore.write),
  );
  final requireWifiForServerDetection = await syncDetectionSettingsStore
      .readRequireWifiForServerDetection();

  getIt.registerSingleton<AppDatabase>(database);
  getIt.registerSingleton<AppConfigStore>(appConfigStore);
  getIt.registerSingleton<DeviceIdentityProvider>(deviceIdentityProvider);
  getIt.registerSingleton<SyncEndpointStore>(syncEndpointStore);
  getIt.registerSingleton<SyncDetectionSettingsStore>(
    syncDetectionSettingsStore,
  );
  getIt.registerLazySingleton<DeviceWifiConnectivity>(
    () => ConnectivityPlusWifiConnectivity(),
  );
  getIt.registerLazySingleton<BackupFileAccess>(() => SystemBackupFileAccess());
  getIt.registerLazySingleton<BackupFileCodec>(() => ZipBackupFileCodec());
  getIt.registerLazySingleton<GoogleDriveAuthService>(
    () => GoogleDriveAuthService(),
  );
  getIt.registerLazySingleton<BackupStore>(
    () => GoogleDriveBackupStore(authService: getIt<GoogleDriveAuthService>()),
  );

  getIt.registerLazySingleton<ProveedorDao>(
    () => getIt<AppDatabase>().proveedorDao,
  );
  getIt.registerLazySingleton<ProveedorProjectionStore>(
    () => DriftProveedorProjectionStore(getIt<ProveedorDao>()),
  );
  getIt.registerLazySingleton<ProveedorRepository>(
    () => ProveedorRepositoryImpl(getIt<ProveedorDao>()),
  );
  getIt.registerLazySingleton<ClienteDao>(
    () => getIt<AppDatabase>().clienteDao,
  );
  getIt.registerLazySingleton<CustomerCardRepository>(
    () => DriftCustomerCardRepository(getIt<CustomerCardStore>()),
  );
  getIt.registerLazySingleton<CustomerCardRenderer>(() => CustomerCardPdf());
  getIt.registerLazySingleton<CustomerCardDocuments>(
    () => DriftCustomerCardDocuments(
      db: getIt<AppDatabase>(),
      renderer: getIt<CustomerCardRenderer>(),
      context: getIt<LocalCommandContext>(),
    ),
  );
  getIt.registerLazySingleton<CustomerLoyaltyStore>(
    () => DriftCustomerLoyaltyStore(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<CustomerCardStore>(
    () => DriftCustomerCardStore(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<SupplierOrderLayoutStore>(
    () => DriftSupplierOrderLayoutStore(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<SupplierOrderProjectionStore>(
    () => DriftSupplierOrderStore(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<SupplierOrderReader>(
    () => getIt<SupplierOrderRepository>() as SupplierOrderReader,
  );
  getIt.registerLazySingleton<SupplierOrderRepository>(
    () => DriftSupplierOrderRepository(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<ClienteProjectionStore>(
    () => DriftClienteProjectionStore(getIt<ClienteDao>()),
  );
  getIt.registerLazySingleton<ClienteRepository>(
    () => ClienteRepositoryImpl(getIt<ClienteDao>()),
  );
  // El runtime reinicia DI y el árbol de pantallas al cambiar base/origen.
  // Factory captura la base vigente y el modo efectivo al abrir cada lector.
  getIt.registerFactory<LoyaltyOverviewRepository>(
    () => LoyaltyOverviewRepositoryImpl(
      getIt<AppDatabase>(),
      mode: getIt<AppConfigController>().mode,
    ),
  );
  getIt.registerLazySingleton<ClienteResumenRepository>(
    () => ClienteResumenRepositoryImpl(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<EspacioDao>(
    () => EspacioDao(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<CategoriaDao>(
    () => CategoriaDao(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<ProductoDao>(
    () => ProductoDao(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<EventDao>(() => EventDao(getIt<AppDatabase>()));
  getIt.registerLazySingleton<QuotationDao>(
    () => getIt<AppDatabase>().quotationDao,
  );
  getIt.registerLazySingleton<QuotationProjectionStore>(
    () => getIt<QuotationDao>(),
  );
  getIt.registerLazySingleton<FinancialCategoryDao>(
    () => getIt<AppDatabase>().financialCategoryDao,
  );
  getIt.registerLazySingleton<FinancialEntryDao>(
    () => getIt<AppDatabase>().financialEntryDao,
  );
  getIt.registerLazySingleton<UnitDao>(() => UnitDao(getIt<AppDatabase>()));
  getIt.registerLazySingleton<InventoryDao>(
    () => InventoryDao(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<EventRefDao>(
    () => EventRefDao(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<SyncCheckpointDao>(
    () => SyncCheckpointDao(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<DatabaseStateReader>(
    () => DriftDatabaseStateReader(db: getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<DriftRecoverySourceBinder>(
    () => DriftRecoverySourceBinder(
      db: getIt<AppDatabase>(),
      directory: recoveryDirectory,
      mode: () => getIt<AppConfigController>().mode,
    ),
  );
  getIt.registerLazySingleton<RecoverySourceBinder>(
    () => getIt<DriftRecoverySourceBinder>(),
  );
  getIt.registerLazySingleton<EmptyDeviceEnrollment>(
    () => DriftEmptyDeviceEnrollment(
      runtimeInstallation: getIt<SyncInstallation>(),
      connections: connections,
      binder: getIt<DriftRecoverySourceBinder>(),
      network: getIt<SyncNetworkGate>(),
    ),
  );
  getIt.registerFactory<RecoveryAdminClient>(() => HttpRecoveryAdminClient());
  getIt.registerFactory<ServerActivityClient>(() => HttpRecoveryAdminClient());
  getIt.registerLazySingleton<RecoveryDestinationInspector>(
    () => HttpRecoveryDestinationInspector(),
  );
  getIt.registerLazySingleton<RecoveryReadinessService>(
    () => RecoveryReadinessService(
      source: getIt<RecoverySnapshotSource>(),
      openSnapshot: SqliteRecoverySnapshot.open,
      sourceBinder: getIt<RecoverySourceBinder>(),
      verifyRelocation: connections.verifyRecoveryRelocation,
      requestConnection: (destination, package, {server, generation}) =>
          connections.authorizeRecovery(
            destination,
            package,
            inspector: getIt<RecoveryDestinationInspector>(),
            server: server,
            generation: generation,
          ),
      transportFactory: (journal) => HttpRecoveryTransport(
        mode: getIt<AppConfigController>().mode,
        destination: Uri.parse(journal['destination'] as String),
        server: journal['server_instance_id'] as String,
        generation: journal['generation_id'] as String,
        token: journal['recovery_token'] as String,
      ),
      privateDirectory: () async => Directory(
        '${(await getApplicationSupportDirectory()).path}/server-recovery',
      ),
      deviceId: deviceId,
      appRevision: const String.fromEnvironment(
        'POS_APP_REVISION',
        defaultValue: '0.1.0+1;revision_unknown',
      ),
    ),
  );
  getIt.registerLazySingleton<RecoverySnapshotSource>(
    () => DriftRecoverySnapshotSource(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<DatabaseSnapshotService>(
    () => DriftDatabaseSnapshotService(
      db: getIt<AppDatabase>(),
      stateReader: getIt<DatabaseStateReader>(),
    ),
  );
  getIt.registerLazySingleton<DatabaseRestoreService>(
    () => DriftDatabaseRestoreService(db: getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<DriftSyncPersistence>(
    () => DriftSyncPersistence(
      db: getIt<AppDatabase>(),
      eventDao: getIt<EventDao>(),
      eventRefDao: getIt<EventRefDao>(),
      syncCheckpointDao: getIt<SyncCheckpointDao>(),
    ),
  );
  getIt.registerLazySingleton<SyncPersistence>(
    () => getIt<DriftSyncPersistence>(),
  );
  getIt.registerLazySingleton<SyncedEventHistory>(
    () => getIt<DriftSyncPersistence>(),
  );
  getIt.registerLazySingleton<SyncedEventStore>(
    () => DriftSyncedEventStore(db: getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<EspacioProjectionStore>(
    () => DriftEspacioProjectionStore(espacioDao: getIt<EspacioDao>()),
  );
  getIt.registerLazySingleton<CategoriaProjectionStore>(
    () => DriftCategoriaProjectionStore(categoriaDao: getIt<CategoriaDao>()),
  );
  getIt.registerLazySingleton<ProductoProjectionStore>(
    () => DriftProductoProjectionStore(productoDao: getIt<ProductoDao>()),
  );
  getIt.registerLazySingleton<InventoryProjectionStore>(
    () => DriftInventoryProjectionStore(
      inventoryDao: getIt<InventoryDao>(),
      unitDao: getIt<UnitDao>(),
    ),
  );
  getIt.registerLazySingleton<VariantInventoryMemoryDao>(
    () => VariantInventoryMemoryDao(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<VariantInventoryMemoryStore>(
    () => DriftVariantInventoryMemoryStore(
      dao: getIt<VariantInventoryMemoryDao>(),
    ),
  );
  getIt.registerLazySingleton<VariantInventoryTrackingStore>(
    () => DriftVariantInventoryTrackingStore(
      inventoryDao: getIt<InventoryDao>(),
      productoDao: getIt<ProductoDao>(),
    ),
  );
  getIt.registerLazySingleton<CashCutReportRepository>(
    () => CashCutReportRepositoryImpl(
      getIt<AppDatabase>(),
      getIt<ConfirmedSaleRepository>(),
    ),
  );
  getIt.registerLazySingleton<CashRepository>(
    () => CashRepositoryImpl(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<CashProjectionStore>(
    () => DriftCashProjectionStore(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<AccountBalanceBaselineProjectionStore>(
    () => DriftAccountBalanceBaselineProjectionStore(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<FinancialCategoryProjectionStore>(
    () => DriftFinancialCategoryProjectionStore(
      db: getIt<AppDatabase>(),
      dao: getIt<FinancialCategoryDao>(),
    ),
  );
  getIt.registerLazySingleton<FinancialEntryProjectionStore>(
    () => DriftFinancialEntryProjectionStore(
      db: getIt<AppDatabase>(),
      dao: getIt<FinancialEntryDao>(),
    ),
  );

  getIt.registerLazySingleton<EspacioRepository>(
    () => EspacioRepositoryImpl(espacioDao: getIt<EspacioDao>()),
  );
  getIt.registerLazySingleton<CategoriaRepository>(
    () => CategoriaRepositoryImpl(categoriaDao: getIt<CategoriaDao>()),
  );
  getIt.registerLazySingleton<ProductoRepository>(
    () => ProductoRepositoryImpl(productoDao: getIt<ProductoDao>()),
  );
  getIt.registerLazySingleton<MargenPromedioRepository>(
    () => MargenPromedioRepositoryImpl(productoDao: getIt<ProductoDao>()),
  );
  getIt.registerLazySingleton<UnidadInventarioRepository>(
    () => UnidadInventarioRepositoryImpl(unitDao: getIt<UnitDao>()),
  );
  getIt.registerLazySingleton<RecursoInventarioRepository>(
    () => RecursoInventarioRepositoryImpl(inventoryDao: getIt<InventoryDao>()),
  );
  getIt.registerLazySingleton<FinancialCategoryRepository>(
    () => FinancialCategoryRepositoryImpl(getIt<FinancialCategoryDao>()),
  );
  getIt.registerLazySingleton<FinancialEntryRepository>(
    () => FinancialEntryRepositoryImpl(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<TransferSummaryRepository>(
    () => TransferSummaryRepositoryImpl(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<TransferSummaryRepository>(
    () => TransferSummaryRepositoryImpl(
      getIt<AppDatabase>(),
      includeCardNet: true,
    ),
    instanceName: 'bank',
  );
  getIt.registerLazySingleton<AccountBalanceBaselineRepository>(
    () => AccountBalanceBaselineRepositoryImpl(getIt<AppDatabase>()),
  );
  getIt.registerLazySingleton<ArticuloCatalogExportService>(
    () => DriftArticuloCatalogExportService(
      productoDao: getIt<ProductoDao>(),
      configStore: getIt<AppConfigStore>(),
    ),
  );
  // La lectura específica y el parser puro se coordinan sin comandos de escritura.
  getIt.registerLazySingleton<ArticuloImportCatalogReader>(
    () => DriftArticuloImportCatalogReader(getIt<AppDatabase>()),
  );
  // Preparación de altas y actualizaciones con lectura específica, sin escribir.
  getIt.registerLazySingleton<ArticuloImportPreparationService>(
    () => ArticuloImportPreparationService(
      parser: getIt<ArticuloCatalogImportService>(),
      reader: getIt<ArticuloImportCatalogReader>(),
    ),
  );
  getIt.registerLazySingleton<ArticuloCatalogImportService>(
    () => const ArticuloImportCsv(),
  );

  return DataDependencyBootstrap(
    deviceId: deviceId,
    appConfig: appConfig,
    storedSyncBaseUrl: storedSyncBaseUrl,
    requireWifiForServerDetection: requireWifiForServerDetection,
  );
}
