import 'dart:async';
import 'package:pos_flutter/application/recovery/empty_device_enrollment.dart';
import 'package:pos_flutter/presentation/pages/pantalla_principal/server_connection_indicator.dart';
import 'package:pos_flutter/presentation/pages/pantalla_principal/sync_status_screen.dart';
import 'package:pos_flutter/application/sync/sync_status_controller.dart';
import 'package:pos_flutter/application/sync/sync_status_store.dart';
import 'package:pos_flutter/application/sync/sync_activity.dart';
import 'package:pos_flutter/application/sync/models/sync_local_status.dart';
import 'package:pos_flutter/application/recovery/recovery_admin_client.dart';
import 'package:pos_flutter/presentation/pages/recovery/server_administration_screen.dart';
import '../../../support/fake_producto_repository.dart';
import 'package:pos_flutter/domain/articulos/variante_por_codigo_barras.dart';
import 'package:pos_flutter/domain/articulos/articulo_detalle.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/backup/backup_service.dart';
import 'package:pos_flutter/application/commands/local_command_context.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/config/app_config_controller.dart';
import 'package:pos_flutter/application/config/app_config_store.dart';
import 'package:pos_flutter/application/sync/projections/cash_projection_store.dart';
import 'package:pos_flutter/application/sync/projections/cash_session_projection.dart';
import 'package:pos_flutter/application/sync/sync_availability_monitor.dart';
import 'package:pos_flutter/application/sync/models/sync_availability_snapshot.dart';
import 'package:pos_flutter/application/sync/sync_detection_settings_store.dart';
import 'package:pos_flutter/application/sync/sync_endpoint_config.dart';
import 'package:pos_flutter/application/sync/sync_endpoint_store.dart';
import 'package:pos_flutter/application/sync/sync_orchestrator.dart';
import 'package:pos_flutter/application/sync/sync_server_detection_config.dart';
import 'package:pos_flutter/core/di/injection.dart';
import 'package:pos_flutter/domain/articulos/articulo_listado.dart';
import 'package:pos_flutter/domain/articulos/articulo_vinculado_categoria.dart';
import 'package:pos_flutter/domain/categorias/categoria.dart';
import 'package:pos_flutter/domain/repositories/categoria_repository.dart';
import 'package:pos_flutter/domain/repositories/producto_repository.dart';
import 'package:pos_flutter/presentation/pages/gestion_inventario/inventory_management_screen.dart';
import 'package:pos_flutter/presentation/pages/pantalla_principal/menu_lateral.dart';
import 'package:pos_flutter/presentation/pages/pantalla_principal/sync_settings_page.dart';
import 'package:pos_flutter/presentation/pages/pantalla_principal/sync_settings_screen.dart';
import 'package:pos_flutter/application/weighing/scale_gateway.dart';
import 'package:pos_flutter/application/weighing/scale_settings_controller.dart';
import 'package:pos_flutter/application/weighing/scale_session_service.dart';
import 'package:pos_flutter/presentation/pages/basculas/scale_settings_screen.dart';
import '../../../support/fake_scale_gateway.dart';
import '../../../support/fake_scale_settings_store.dart';
import 'package:pos_flutter/application/printing/printer_gateway.dart';
import 'package:pos_flutter/application/printing/printer_settings_controller.dart';
import 'package:pos_flutter/application/printing/ticket_print_service.dart';
import 'package:pos_flutter/presentation/pages/impresoras/printer_settings_screen.dart';
import '../../../support/fake_printer_gateway.dart';
import '../../../support/fake_printer_settings_store.dart';

void main() {
  late _FakeSyncDetectionSettingsStore detectionSettingsStore;
  late SyncServerDetectionConfig serverDetectionConfig;
  late _FakeProductoRepository productoRepository;

  setUp(() async {
    await getIt.reset();
    detectionSettingsStore = _FakeSyncDetectionSettingsStore();
    serverDetectionConfig = SyncServerDetectionConfig();
    productoRepository = _FakeProductoRepository();
    addTearDown(productoRepository.varianteCounts.close);
    final appConfig = AppConfig.initial.copyWith(
      mode: AppMode.serverSync,
      setupCompleted: true,
    );

    getIt.registerSingleton<AppConfigController>(
      AppConfigController(appConfig),
    );
    getIt.registerFactory<RecoveryAdminClient>(() => _UnusedAdminClient());
    getIt.registerSingleton<SyncEndpointConfig>(SyncEndpointConfig());
    getIt.registerSingleton<SyncEndpointStore>(_FakeSyncEndpointStore());
    getIt.registerSingleton<SyncDetectionSettingsStore>(detectionSettingsStore);
    getIt.registerSingleton<SyncServerDetectionConfig>(serverDetectionConfig);
    getIt.registerSingleton<SyncAvailabilityMonitor>(
      _FakeSyncAvailabilityMonitor(),
    );
    getIt.registerSingleton<SyncOrchestrator>(_FakeSyncOrchestrator());
    getIt.registerSingleton<SyncStatusController>(
      SyncStatusController(
        store: _EmptySyncStatusStore(),
        activity: SyncActivity(),
        monitor: getIt<SyncAvailabilityMonitor>(),
      ),
      dispose: (controller) => controller.dispose(),
    );
    getIt.registerSingleton<DatabaseStateReader>(_FakeDatabaseStateReader());
    getIt.registerSingleton<CategoriaRepository>(_FakeCategoriaRepository());
    getIt.registerSingleton<ProductoRepository>(productoRepository);
  });

  tearDown(() async {
    await getIt.reset();
  });

  testWidgets(
    'sincronización cruza barrera, cierra drawer y restaura al volver',
    (tester) async {
      final key = GlobalKey<ScaffoldState>();
      var allowed = false;
      var restored = 0;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            key: key,
            drawer: MenuLateral(
              beforeNavigate: () async => allowed,
              afterNavigate: () => restored++,
            ),
            body: const SizedBox(),
          ),
        ),
      );
      key.currentState!.openDrawer();
      await tester.pumpAndSettle();
      await tester.tap(find.byType(ServerConnectionIndicator));
      await tester.pumpAndSettle();
      expect(find.byType(SyncStatusScreen), findsNothing);
      expect(key.currentState!.isDrawerOpen, isTrue);
      allowed = true;
      await tester.tap(find.byType(ServerConnectionIndicator));
      await tester.pumpAndSettle();
      expect(find.byType(SyncStatusScreen), findsOneWidget);
      expect(key.currentState!.isDrawerOpen, isFalse);
      await tester.tap(find.text('Cerrar'));
      await tester.pumpAndSettle();
      expect(restored, 1);
    },
  );

  testWidgets(
    'administración abre desde menú y respeta modo instalado',
    (tester) async {
      final key = GlobalKey<ScaffoldState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            key: key,
            drawer: const MenuLateral(),
            body: const SizedBox(),
          ),
        ),
      );
      key.currentState!.openDrawer();
      await tester.pumpAndSettle();
      await tester.tap(find.text('Administración del servidor'));
      await tester.pumpAndSettle();
      expect(find.byType(ServerAdministrationScreen), findsOneWidget);
      expect(find.text('Acceder a la administración'), findsOneWidget);
      expect(
        find.byKey(const ValueKey('server_admin_password')),
        findsOneWidget,
      );
      expect(find.text('Panel de administración'), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      getIt<AppConfigController>().update(
        getIt<AppConfigController>().config.copyWith(mode: AppMode.standalone),
      );
      key.currentState!.openDrawer();
      await tester.pumpAndSettle();
      expect(find.text('Administración del servidor'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );

  testWidgets(
    'administración no aparece en móvil',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: MenuLateral())),
      );
      expect(find.text('Administración del servidor'), findsNothing);
    },
    variant: TargetPlatformVariant.only(TargetPlatform.android),
  );

  for (final mode in AppMode.values) {
    testWidgets('B09 Configuracion opens local Basculas in ${mode.name}', (
      tester,
    ) async {
      getIt<AppConfigController>().update(
        getIt<AppConfigController>().config.copyWith(mode: mode),
      );
      final gateway = FakeScaleGateway();
      final service = ScaleSessionService(gateway);
      final settings = ScaleSettingsController(
        FakeScaleSettingsStore(),
        sessionService: () => service,
      );
      await settings.load();
      getIt.registerSingleton<ScaleGateway>(gateway);
      getIt.registerSingleton<ScaleSessionService>(service);
      getIt.registerSingleton<ScaleSettingsController>(settings);
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SyncSettingsScreen())),
      );
      await tester.scrollUntilVisible(
        find.text('Básculas'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Básculas'));
      await tester.pumpAndSettle();
      final screen = tester.widget<ScaleSettingsScreen>(
        find.byType(ScaleSettingsScreen),
      );
      expect(screen.controller, same(settings));
      expect(screen.service, same(service));
      expect(gateway.calls, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await settings.dispose();
      await service.dispose();
    });

    testWidgets('Configuracion opens local Impresoras in ${mode.name}', (
      tester,
    ) async {
      getIt<AppConfigController>().update(
        getIt<AppConfigController>().config.copyWith(mode: mode),
      );
      final gateway = FakePrinterGateway();
      final printers = PrinterSettingsController(FakePrinterSettingsStore());
      await printers.load();
      final service = TicketPrintService(gateway);
      getIt.registerSingleton<PrinterGateway>(gateway);
      getIt.registerSingleton<PrinterSettingsController>(printers);
      getIt.registerSingleton<TicketPrintService>(service);
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SyncSettingsScreen())),
      );
      await tester.scrollUntilVisible(
        find.text('Impresoras'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Impresoras'));
      await tester.pumpAndSettle();
      final screen = tester.widget<PrinterSettingsScreen>(
        find.byType(PrinterSettingsScreen),
      );
      expect(screen.controller, same(printers));
      expect(screen.gateway, same(gateway));
      expect(screen.printService, same(service));
      expect(gateway.calls, isEmpty);
      await tester.pumpWidget(const SizedBox());
      await printers.dispose();
      await service.dispose();
    });
  }

  testWidgets('ruta del menú espera permiso de navegación y puede denegarse', (
    tester,
  ) async {
    final scaffoldKey = GlobalKey<ScaffoldState>();
    final gate = Completer<bool>();
    var calls = 0;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          key: scaffoldKey,
          drawer: MenuLateral(
            beforeNavigate: () {
              calls++;
              return gate.future;
            },
          ),
        ),
      ),
    );
    scaffoldKey.currentState!.openDrawer();
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Configuracion'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.tap(find.text('Configuracion'));
    await tester.pump();
    expect(calls, 1);
    expect(find.byType(SyncSettingsPage), findsNothing);
    expect(scaffoldKey.currentState!.isDrawerOpen, isTrue);
    gate.complete(false);
    await tester.pumpAndSettle();
    expect(find.byType(SyncSettingsPage), findsNothing);
    expect(scaffoldKey.currentState!.isDrawerOpen, isTrue);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          key: scaffoldKey,
          drawer: MenuLateral(beforeNavigate: () async => true),
        ),
      ),
    );
    await tester.tap(find.text('Configuracion'));
    await tester.pumpAndSettle();
    expect(find.byType(SyncSettingsPage), findsOneWidget);
    expect(scaffoldKey.currentState!.isDrawerOpen, isFalse);
  });

  testWidgets('Configuracion opens settings as a full page', (tester) async {
    final scaffoldKey = GlobalKey<ScaffoldState>();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          key: scaffoldKey,
          drawer: const MenuLateral(),
          body: const SizedBox.shrink(),
        ),
      ),
    );

    scaffoldKey.currentState!.openDrawer();
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Configuracion'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Configuracion'));
    await tester.pumpAndSettle();

    expect(find.byType(SyncSettingsPage), findsOneWidget);
    expect(find.byType(SyncSettingsScreen), findsOneWidget);
    expect(find.widgetWithText(AppBar, 'Configuracion'), findsOneWidget);
  });

  testWidgets('Gestión de inventarios opens inventory management', (
    tester,
  ) async {
    final scaffoldKey = GlobalKey<ScaffoldState>();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          key: scaffoldKey,
          drawer: const MenuLateral(),
          body: const SizedBox.shrink(),
        ),
      ),
    );

    scaffoldKey.currentState!.openDrawer();
    await tester.pumpAndSettle();

    await tester.scrollUntilVisible(
      find.text('Gestión de inventarios'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    await tester.tap(find.text('Gestión de inventarios'));
    await tester.pumpAndSettle();

    expect(find.byType(InventoryManagementScreen), findsOneWidget);
    expect(
      find.widgetWithText(AppBar, 'GESTIÓN DEL INVENTARIO'),
      findsOneWidget,
    );
  });

  testWidgets('el badge de inventarios muestra las variantes dadas de alta', (
    tester,
  ) async {
    final counts = productoRepository.varianteCounts;
    final scaffoldKey = GlobalKey<ScaffoldState>();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          key: scaffoldKey,
          drawer: const MenuLateral(),
          body: const SizedBox.shrink(),
        ),
      ),
    );

    scaffoldKey.currentState!.openDrawer();
    await tester.pumpAndSettle();

    // El ListView del drawer es lazy: la entrada se construye al hacer scroll.
    await tester.scrollUntilVisible(
      find.text('Gestión de inventarios'),
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    final inventoryTile = find.widgetWithText(
      ListTile,
      'Gestión de inventarios',
    );
    expect(
      find.descendant(of: inventoryTile, matching: find.text('0')),
      findsNothing,
    );

    counts.add(7);
    await tester.pumpAndSettle();

    expect(
      find.descendant(of: inventoryTile, matching: find.text('7')),
      findsOneWidget,
    );

    counts.add(1);
    await tester.pumpAndSettle();

    expect(
      find.descendant(of: inventoryTile, matching: find.text('1')),
      findsOneWidget,
    );
  });

  testWidgets(
    'Sync settings applies the selected snapshot option and shows byte progress',
    (tester) async {
      final enrollment = _PendingEnrollment();
      getIt.registerSingleton<EmptyDeviceEnrollment>(enrollment);
      await tester.pumpWidget(
        const MaterialApp(home: Scaffold(body: SyncSettingsScreen())),
      );
      final option = find.text('Descargar base inicial del servidor');
      await tester.scrollUntilVisible(
        option,
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(option);
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Aplicar'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Aplicar'));
      await tester.pump();
      expect(enrollment.preferCurrentSnapshot, isFalse);
      enrollment.progress!(1048576, 2097152);
      await tester.pump();
      expect(
        find.text('Descargando base inicial: 1.0 de 2.0 MB'),
        findsOneWidget,
      );
      enrollment.pending.completeError(StateError('Intento interrumpido'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        option,
        -200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(option);
      await tester.pumpAndSettle();
      enrollment.pending = Completer<bool>();
      await tester.scrollUntilVisible(
        find.text('Aplicar'),
        200,
        scrollable: find.byType(Scrollable).first,
      );
      await tester.tap(find.text('Aplicar'));
      await tester.pump();
      expect(enrollment.preferCurrentSnapshot, isTrue);
      enrollment.pending.completeError(StateError('Final del ensayo'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('Sync settings persists wifi detection preference', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SyncSettingsScreen())),
    );

    final wifiSwitch = find.text('Detectar servidor solo con WiFi');

    await tester.scrollUntilVisible(
      wifiSwitch,
      200,
      scrollable: find.byType(Scrollable).first,
    );
    await tester.pumpAndSettle();

    await tester.tap(wifiSwitch);
    await tester.pumpAndSettle();

    expect(detectionSettingsStore.savedValues, [true]);
    expect(serverDetectionConfig.requireWifiForServerDetection, isTrue);
  });

  testWidgets('Sync settings shows installed mode without mode selector', (
    tester,
  ) async {
    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SyncSettingsScreen())),
    );

    expect(find.byType(DropdownButtonFormField<AppMode>), findsNothing);
    expect(find.text('Modo de operacion'), findsOneWidget);
    expect(find.text('Servidor'), findsOneWidget);
    expect(find.text('Instalado'), findsOneWidget);
    expect(
      find.text('El modo de operacion queda fijo despues de la instalacion.'),
      findsOneWidget,
    );
    expect(find.text('Guardar configuracion local'), findsNothing);
  });

  testWidgets('el menu muestra caja solo con la captura habilitada', (
    tester,
  ) async {
    final scaffoldKey = GlobalKey<ScaffoldState>();

    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          key: scaffoldKey,
          drawer: const MenuLateral(),
          body: const SizedBox.shrink(),
        ),
      ),
    );
    scaffoldKey.currentState!.openDrawer();
    await tester.pumpAndSettle();

    expect(find.text('Apertura y corte de caja'), findsOneWidget);

    getIt<AppConfigController>().update(
      getIt<AppConfigController>().config.copyWith(cashEnabled: false),
    );
    await tester.pumpAndSettle();

    expect(find.text('Apertura y corte de caja'), findsNothing);
  });

  testWidgets('Configuracion cambia la captura de caja de la instalacion', (
    tester,
  ) async {
    final saved = <AppConfig>[];
    getIt.registerSingleton<AppConfigStore>(_FakeAppConfigStore(saved));
    getIt.registerSingleton<LocalCommandContext>(
      const LocalCommandContext(deviceId: 'device-1', userId: 'user-1'),
    );
    getIt.registerSingleton<CashProjectionStore>(_FakeCashProjectionStore());
    final controller = getIt<AppConfigController>();

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SyncSettingsScreen())),
    );

    final tile = find.widgetWithText(SwitchListTile, 'Corte de caja');
    await tester.scrollUntilVisible(
      tile,
      200,
      scrollable: find.byType(Scrollable).first,
    );

    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();

    expect(
      tester.widget<SwitchListTile>(tile).value,
      controller.config.cashEnabled,
    );

    await tester.tap(tile);
    await tester.pumpAndSettle();

    expect(controller.config.cashEnabled, isFalse);
    expect(saved.single.cashEnabled, isFalse);
  });

  testWidgets('Configuracion no cambia la captura con caja abierta', (
    tester,
  ) async {
    final saved = <AppConfig>[];
    getIt.registerSingleton<AppConfigStore>(_FakeAppConfigStore(saved));
    getIt.registerSingleton<LocalCommandContext>(
      const LocalCommandContext(deviceId: 'device-1', userId: 'user-1'),
    );
    getIt.registerSingleton<CashProjectionStore>(
      _FakeCashProjectionStore(openSession: true),
    );
    final controller = getIt<AppConfigController>();

    await tester.pumpWidget(
      const MaterialApp(home: Scaffold(body: SyncSettingsScreen())),
    );

    final tile = find.widgetWithText(SwitchListTile, 'Corte de caja');
    await tester.scrollUntilVisible(
      tile,
      200,
      scrollable: find.byType(Scrollable).first,
    );

    await tester.ensureVisible(tile);
    await tester.pumpAndSettle();

    await tester.tap(tile);
    await tester.pumpAndSettle();

    expect(controller.config.cashEnabled, isTrue);
    expect(saved, isEmpty);
    expect(
      find.text('Cierra la caja de esta terminal antes de cambiar el ajuste.'),
      findsOneWidget,
    );
  });
}

class _FakeAppConfigStore implements AppConfigStore {
  _FakeAppConfigStore(this.saved);
  final List<AppConfig> saved;

  @override
  Future<AppConfig> readConfig() async => AppConfig.initial;

  @override
  Future<void> saveConfig(AppConfig config) async => saved.add(config);
}

class _FakeCashProjectionStore implements CashProjectionStore {
  _FakeCashProjectionStore({this.openSession = false});
  final bool openSession;

  @override
  Future<CashSessionProjection?> current(String deviceId) async => openSession
      ? CashSessionProjection(
          id: 'session-1',
          active: true,
          version: 1,
          createdEventId: 'event-1',
          lastEventId: 'event-1',
          lastServerSequence: null,
          deviceId: deviceId,
          openedByUserId: 'user-1',
          status: 'open',
          openedAtMs: 0,
          openingMinor: 0,
        )
      : null;

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSyncEndpointStore implements SyncEndpointStore {
  @override
  Future<String?> readBaseUrl() async => null;

  @override
  Future<void> saveBaseUrl(String baseUrl) async {}
}

class _FakeSyncDetectionSettingsStore implements SyncDetectionSettingsStore {
  final savedValues = <bool>[];

  @override
  Future<bool> readRequireWifiForServerDetection() async => false;

  @override
  Future<void> saveRequireWifiForServerDetection(bool enabled) async {
    savedValues.add(enabled);
  }
}

class _FakeSyncAvailabilityMonitor implements SyncAvailabilityMonitor {
  @override
  SyncAvailabilitySnapshot get snapshot =>
      const SyncAvailabilitySnapshot.unknown();

  @override
  Stream<SyncAvailabilitySnapshot> get snapshots => const Stream.empty();

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSyncOrchestrator implements SyncOrchestrator {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeDatabaseStateReader implements DatabaseStateReader {
  @override
  Future<DatabaseState> readState() async {
    return const DatabaseState(eventCount: 0, lastLocalSequence: 0);
  }
}

class _FakeCategoriaRepository implements CategoriaRepository {
  @override
  Future<List<Categoria>> obtenerCategorias() async => const [];

  @override
  Stream<List<Categoria>> watchCategorias() => Stream.value(const []);
}

class _FakeProductoRepository extends FakeProductoRepository {
  @override
  Future<List<VariantePorCodigoBarras>> buscarVariantesPorCodigoBarras(
    String codigo, {
    bool incluirInactivas = false,
  }) async => const [];

  // Un controlador sin oyentes también debe poder cerrarse en tearDown.
  _FakeProductoRepository()
    : varianteCounts = StreamController<int>.broadcast();

  /// Emisiones sucesivas del conteo de variantes; cada una rebuilds el badge.
  final StreamController<int> varianteCounts;

  @override
  Future<ArticuloDetalle?> obtenerDetalle(String productoId) async => null;

  @override
  Future<List<ArticuloVinculadoCategoria>> obtenerArticulosPorCategoria(
    String categoriaId,
  ) async => const [];

  @override
  Stream<List<ArticuloListado>> watchArticulos({
    String busqueda = '',
    Set<String> categoriaIds = const <String>{},
    bool incluirSinCategoria = false,
    Set<String> proveedorIds = const <String>{},
  }) {
    return Stream.value(const []);
  }

  @override
  Stream<int> watchVariantesActivasCount() => varianteCounts.stream;
}

class _UnusedAdminClient implements RecoveryAdminClient {
  @override
  void cancel() {}
  @override
  dynamic noSuchMethod(Invocation invocation) =>
      throw StateError('No remote call expected');
}

class _EmptySyncStatusStore implements SyncStatusStore {
  @override
  Stream<SyncLocalStatus> watch() =>
      Stream.value(const SyncLocalStatus(pending: 0, problems: []));
}

class _PendingEnrollment implements EmptyDeviceEnrollment {
  var pending = Completer<bool>();
  bool? preferCurrentSnapshot;
  void Function(int, int)? progress;
  @override
  Future<bool> checkAndInstall(
    String endpoint, {
    required AppMode mode,
    AppConfig? setupConfig,
    bool preferCurrentSnapshot = false,
    void Function(int, int)? onProgress,
    required void Function() onDownloading,
  }) {
    this.preferCurrentSnapshot = preferCurrentSnapshot;
    progress = onProgress;
    onDownloading();
    return pending.future;
  }
}
