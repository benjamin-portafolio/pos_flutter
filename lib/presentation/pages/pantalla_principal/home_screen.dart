import '../../../application/config/app_config.dart';
import '../../../application/config/app_config_controller.dart';
import 'server_connection_indicator.dart';
import 'dart:async';
import '../../../application/reports/reports_access_service.dart';
import '../../../core/di/injection.dart';
import '../informes/reports_password_dialog.dart';

import 'package:flutter/material.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:pos_flutter/presentation/pages/articulos/articles_screen.dart';
import 'package:pos_flutter/presentation/pages/caja/caja_screen.dart';
import 'package:pos_flutter/presentation/pages/finanzas/ingresos_y_gastos_screen.dart';
import 'package:pos_flutter/presentation/pages/gestion_clientes/clientes_screen.dart';
import 'package:pos_flutter/presentation/pages/informes/reports_screen.dart';
import '../hoy/today_sales_screen.dart';
import 'package:pos_flutter/presentation/pages/pantalla_principal/menu_lateral.dart';

class HomeScreen extends StatefulWidget {
  const HomeScreen({super.key});

  @override
  State<HomeScreen> createState() => _HomeScreenState();
}

class _HomeScreenState extends State<HomeScreen> {
  int _currentIndex = 2;
  bool _navigating = false;
  bool _checkingReportsAccess = false;
  bool _restoreAfterMenu = false;
  bool _restoreAfterSyncDetails = false;
  bool _restoreAfterMenuRoute = false;
  final _caja = GlobalKey<CajaScreenState>();
  final _scaffold = GlobalKey<ScaffoldState>();

  late final List<Widget> _screens = [
    const ReportsScreen(),
    const TodaySalesScreen(),
    CajaScreen(key: _caja, onOpenCaja: () => _onTabTapped(2)),
    ArticlesScreen(onOpenCaja: () => _onTabTapped(2)),
    const ClientesScreen(embedded: true),
  ];

  Future<bool> _prepareNavigation() async {
    if (_navigating || _checkingReportsAccess) return false;
    _navigating = true;
    try {
      final allowed = await _caja.currentState?.prepareToLeave() ?? true;
      return mounted && allowed;
    } finally {
      _navigating = false;
    }
  }

  Future<void> _onTabTapped(int index) async {
    if (_checkingReportsAccess) return;
    final restore = _caja.currentState?.isReaderEnabled == true;
    if (index == _currentIndex || !await _prepareNavigation()) return;
    if (!mounted) return;
    if (index == 0) {
      _checkingReportsAccess = true;
      try {
        final allowed = await requestReportsAccess(
          context,
          getIt<ReportsAccessService>(),
        );
        if (!mounted) return;
        if (!allowed) {
          if (restore) _caja.currentState?.restoreReader();
          return;
        }
      } finally {
        _checkingReportsAccess = false;
      }
    }
    setState(() => _currentIndex = index);
  }

  Future<void> _openMenu() async {
    final restore = _caja.currentState?.isReaderEnabled == true;
    if (await _prepareNavigation()) {
      _restoreAfterMenu = restore;
      _scaffold.currentState?.openDrawer();
    }
  }

  Future<bool> _prepareSyncDetails() async {
    final restore = _caja.currentState?.isReaderEnabled == true;
    final allowed = await _prepareNavigation();
    if (allowed) _restoreAfterSyncDetails = restore;
    return allowed;
  }

  void _closeSyncDetails() {
    if (_restoreAfterSyncDetails && mounted) {
      _caja.currentState?.restoreReader();
    }
    _restoreAfterSyncDetails = false;
  }

  Future<void> _openFinancialEntries() async {
    final restore = _caja.currentState?.isReaderEnabled == true;
    if (!await _prepareNavigation() || !mounted) return;
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(builder: (_) => const IngresosYGastosScreen()),
      );
    } finally {
      if (restore && mounted) _caja.currentState?.restoreReader();
    }
  }

  Future<bool> _beforeMenuNavigate() async {
    final restore =
        _restoreAfterMenu || _caja.currentState?.isReaderEnabled == true;
    final allowed = await _prepareNavigation();
    if (allowed) {
      _restoreAfterMenu = false;
      _restoreAfterMenuRoute = restore;
    }
    return allowed;
  }

  void _afterMenuNavigate() {
    if (_restoreAfterMenuRoute) {
      _restoreAfterMenuRoute = false;
      _caja.currentState?.restoreReader();
    }
  }

  void _drawerChanged(bool open) {
    if (!open && _restoreAfterMenu) {
      _restoreAfterMenu = false;
      _caja.currentState?.restoreReader();
    }
  }

  Future<void> _leave() async {
    if (!await _prepareNavigation() || !mounted) return;
    final navigator = Navigator.of(context);
    if (defaultTargetPlatform == TargetPlatform.android &&
        !navigator.canPop()) {
      // Atrás en la raíz termina la actividad después de resolver la cola;
      // quitar la única ruta del Navigator dejaría el contenedor vacío.
      await SystemNavigator.pop();
    } else {
      navigator.pop();
    }
  }

  @override
  Widget build(BuildContext context) => PopScope<void>(
    canPop:
        defaultTargetPlatform != TargetPlatform.macOS &&
        defaultTargetPlatform != TargetPlatform.windows &&
        defaultTargetPlatform != TargetPlatform.android,
    onPopInvokedWithResult: (didPop, _) {
      if (!didPop) unawaited(_leave());
    },
    child: Scaffold(
      key: _scaffold,
      appBar: AppBar(
        title: StreamBuilder<AppConfig>(
          initialData: getIt<AppConfigController>().config,
          stream: getIt<AppConfigController>().changes,
          builder: (context, snapshot) => Text(switch (_currentIndex) {
            3 => 'Artículos',
            4 => 'Gestión de clientes',
            _ => snapshot.data!.businessName,
          }),
        ),
        leading: IconButton(
          tooltip: MaterialLocalizations.of(context).openAppDrawerTooltip,
          icon: const Icon(Icons.menu),
          onPressed: _openMenu,
        ),
        actions: [
          ServerConnectionIndicator(
            compact: true,
            onOpen: _prepareSyncDetails,
            onClose: _closeSyncDetails,
          ),
          IconButton(icon: const Icon(Icons.person_add), onPressed: () {}),
          IconButton(
            tooltip: 'Ingresos y gastos',
            icon: const Icon(Icons.swap_horiz),
            onPressed: _openFinancialEntries,
          ),
        ],
      ),
      // El botón espera el drenaje antes de exponer operaciones del menú.
      drawerEnableOpenDragGesture: false,
      onDrawerChanged: _drawerChanged,
      drawer: MenuLateral(
        beforeNavigate: _beforeMenuNavigate,
        afterNavigate: _afterMenuNavigate,
        onOpenClientes: () {
          _restoreAfterMenu = false;
          Navigator.of(context).pop();
          unawaited(_onTabTapped(4));
        },
        onOpenCaja: () {
          if (mounted) _onTabTapped(2);
        },
      ),
      body: _screens[_currentIndex],
      bottomNavigationBar: BottomNavigationBar(
        currentIndex: _currentIndex,
        onTap: _onTabTapped,
        type: BottomNavigationBarType.fixed,
        selectedItemColor: Colors.blue,
        items: const [
          BottomNavigationBarItem(
            icon: Icon(Icons.bar_chart),
            label: 'Informes',
          ),
          BottomNavigationBarItem(icon: Icon(Icons.attach_money), label: 'Hoy'),
          BottomNavigationBarItem(
            icon: Icon(Icons.point_of_sale),
            label: 'Caja',
          ),
          BottomNavigationBarItem(icon: Icon(Icons.list), label: 'Artículos'),
          BottomNavigationBarItem(icon: Icon(Icons.people), label: 'Clientes'),
        ],
      ),
    ),
  );
}
