import '../recovery/server_administration_access.dart';
import '../recovery/server_administration_screen.dart';
import '../../../application/commands/cotizaciones/recuperar_cotizacion_result.dart';
import '../cotizaciones/quotations_screen.dart';
import '../caja/cash_management_screen.dart';
import '../cuenta/declarar_saldo_cuenta_screen.dart';
import '../gestion_clientes/clientes_screen.dart';
import 'package:flutter/material.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/config/app_config_controller.dart';
import 'package:pos_flutter/core/di/injection.dart';
import 'package:pos_flutter/domain/repositories/producto_repository.dart';
import 'package:pos_flutter/presentation/pages/finanzas/ingresos_y_gastos_screen.dart';
import 'package:pos_flutter/presentation/pages/gestion_inventario/inventory_management_screen.dart';
import 'package:pos_flutter/presentation/pages/gestion_mesa/table_management.dart';
import 'package:pos_flutter/presentation/pages/pantalla_principal/sync_settings_page.dart';
import 'server_connection_indicator.dart';

class MenuLateral extends StatelessWidget {
  const MenuLateral({
    this.onOpenCaja,
    this.onOpenClientes,
    this.beforeNavigate,
    this.afterNavigate,
    super.key,
  });

  final VoidCallback? onOpenCaja;
  final VoidCallback? onOpenClientes;
  final Future<bool> Function()? beforeNavigate;
  final VoidCallback? afterNavigate;

  @override
  Widget build(BuildContext context) {
    return Drawer(
      child: ListView(
        padding: EdgeInsets.zero,
        children: [
          // Encabezado
          StreamBuilder<AppConfig>(
            initialData: getIt<AppConfigController>().config,
            stream: getIt<AppConfigController>().changes,
            builder: (context, snapshot) {
              final name = snapshot.data!.businessName;
              return Container(
                color: Colors.blue,
                padding: EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        CircleAvatar(
                          backgroundColor: Colors.white,
                          child: Text(
                            name.trim().isEmpty
                                ? ''
                                : name.trim().characters.first.toUpperCase(),
                            style: TextStyle(color: Colors.black),
                          ),
                        ),
                        SizedBox(width: 8),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(name, style: TextStyle(color: Colors.white)),
                              Text(
                                "+524341548804",
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                        Icon(Icons.edit, color: Colors.white),
                      ],
                    ),
                  ],
                ),
              );
            },
          ),
          ServerConnectionIndicator(
            openRoute: (builder) => _openMenuRoute<void>(
              context,
              beforeNavigate,
              afterNavigate,
              builder,
            ),
          ),
          _CashMenuTile(
            beforeNavigate: beforeNavigate,
            afterNavigate: afterNavigate,
          ),
          _BankMenuTile(
            beforeNavigate: beforeNavigate,
            afterNavigate: afterNavigate,
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Text(
              "Gestión",
              style: TextStyle(fontWeight: FontWeight.bold),
            ),
          ),
          // Opciones del menú
          ListTile(
            leading: Icon(Icons.settings),
            title: Text("Configuracion"),
            onTap: () => _openMenuRoute<void>(
              context,
              beforeNavigate,
              afterNavigate,
              (_) => const SyncSettingsPage(),
            ),
          ),
          StreamBuilder<AppConfig>(
            initialData: getIt<AppConfigController>().config,
            stream: getIt<AppConfigController>().changes,
            builder: (context, snapshot) {
              if (!canAdministerServer(snapshot.data!.mode)) {
                return const SizedBox.shrink();
              }
              return ListTile(
                leading: const Icon(Icons.dns_outlined),
                title: const Text('Administración del servidor'),
                onTap: () => _openMenuRoute<void>(
                  context,
                  beforeNavigate,
                  afterNavigate,
                  (_) => const ServerAdministrationScreen(),
                ),
              );
            },
          ),
          _QuotationsMenuTile(
            onOpenCaja: onOpenCaja,
            beforeNavigate: beforeNavigate,
            afterNavigate: afterNavigate,
          ),
          _InventoryMenuTile(
            beforeNavigate: beforeNavigate,
            afterNavigate: afterNavigate,
          ),
          ListTile(
            leading: Icon(Icons.swap_horiz),
            title: Text("Ingresos y gastos"),
            onTap: () => _openMenuRoute<void>(
              context,
              beforeNavigate,
              afterNavigate,
              (_) => const IngresosYGastosScreen(),
            ),
          ),
          ListTile(
            leading: Icon(Icons.people),
            title: Text("Gestión de clientes"),
            onTap:
                onOpenClientes ??
                () => _openMenuRoute<void>(
                  context,
                  beforeNavigate,
                  afterNavigate,
                  (_) => const ClientesScreen(),
                ),
          ),
          ListTile(
            leading: Icon(Icons.table_chart),
            title: Text("Gestión de la mesa"),
            trailing: _buildBadge(19),
            onTap: () => _openMenuRoute<void>(
              context,
              beforeNavigate,
              afterNavigate,
              (_) => TableManagementScreen(),
            ),
          ),
        ],
      ),
    );
  }
}

/// La entrada de inventarios muestra cuantas variantes estan dadas de alta.
/// El conteo viene del catalogo local y se actualiza solo cuando cambia. La
/// consulta se abre una vez: el drawer se reconstruye con frecuencia.
class _InventoryMenuTile extends StatefulWidget {
  const _InventoryMenuTile({this.beforeNavigate, this.afterNavigate});
  final Future<bool> Function()? beforeNavigate;
  final VoidCallback? afterNavigate;

  @override
  State<_InventoryMenuTile> createState() => _InventoryMenuTileState();
}

class _InventoryMenuTileState extends State<_InventoryMenuTile> {
  late final Stream<int> _variantCount = getIt<ProductoRepository>()
      .watchVariantesActivasCount();

  @override
  Widget build(BuildContext context) {
    return StreamBuilder<int>(
      stream: _variantCount,
      builder: (context, snapshot) {
        return ListTile(
          leading: const Icon(Icons.inventory),
          title: const Text("Gestión de inventarios"),
          trailing: _buildBadge(snapshot.data ?? 0),
          onTap: () => _openMenuRoute<void>(
            context,
            widget.beforeNavigate,
            widget.afterNavigate,
            (_) => const InventoryManagementScreen(),
          ),
        );
      },
    );
  }
}

Widget _buildBadge(int count) {
  return count > 0
      ? Container(
          padding: EdgeInsets.all(6),
          decoration: BoxDecoration(color: Colors.blue, shape: BoxShape.circle),
          child: Text(
            count.toString(),
            style: TextStyle(color: Colors.white, fontSize: 12),
          ),
        )
      : SizedBox.shrink();
}

/// La entrada de saldo en cuenta solo existe cuando la declaracion esta
/// habilitada en la instalacion. Es una pantalla aparte de caja: el saldo
/// bancario no es efectivo de cajon.
class _BankMenuTile extends StatelessWidget {
  const _BankMenuTile({this.beforeNavigate, this.afterNavigate});
  final Future<bool> Function()? beforeNavigate;
  final VoidCallback? afterNavigate;

  @override
  Widget build(BuildContext context) {
    final controller = getIt<AppConfigController>();
    return StreamBuilder<AppConfig>(
      initialData: controller.config,
      stream: controller.changes,
      builder: (context, snapshot) {
        if (snapshot.data?.bankEnabled != true) return const SizedBox.shrink();
        return ListTile(
          leading: const Icon(Icons.account_balance),
          title: const Text('Saldo en cuenta bancaria'),
          onTap: () => _openMenuRoute<void>(
            context,
            beforeNavigate,
            afterNavigate,
            (_) => const DeclararSaldoCuentaScreen(),
          ),
        );
      },
    );
  }
}

/// La entrada de caja solo existe cuando la captura esta habilitada en la
/// instalacion. Escucha el ajuste para reflejarse sin reiniciar la app.
class _CashMenuTile extends StatelessWidget {
  const _CashMenuTile({this.beforeNavigate, this.afterNavigate});
  final Future<bool> Function()? beforeNavigate;
  final VoidCallback? afterNavigate;

  @override
  Widget build(BuildContext context) {
    final controller = getIt<AppConfigController>();
    return StreamBuilder<AppConfig>(
      initialData: controller.config,
      stream: controller.changes,
      builder: (context, snapshot) {
        if (snapshot.data?.cashEnabled != true) return const SizedBox.shrink();
        return ListTile(
          leading: const Icon(Icons.point_of_sale),
          title: const Text('Apertura y corte de caja'),
          onTap: () => _openMenuRoute<void>(
            context,
            beforeNavigate,
            afterNavigate,
            (_) => const CashManagementScreen(),
          ),
        );
      },
    );
  }
}

/// El resultado vuelve al Home que abrió el drawer y selecciona su Caja.
class _QuotationsMenuTile extends StatefulWidget {
  const _QuotationsMenuTile({
    this.onOpenCaja,
    this.beforeNavigate,
    this.afterNavigate,
  });
  final Future<bool> Function()? beforeNavigate;
  final VoidCallback? afterNavigate;
  final VoidCallback? onOpenCaja;
  @override
  State<_QuotationsMenuTile> createState() => _QuotationsMenuTileState();
}

class _QuotationsMenuTileState extends State<_QuotationsMenuTile> {
  bool _opening = false;
  Future<void> _open() async {
    if (_opening) return;
    setState(() => _opening = true);
    final navigator = Navigator.of(context);
    final ownerRoute = ModalRoute.of(context);
    final onOpenCaja = widget.onOpenCaja;
    try {
      final result = await _openMenuRoute<RecuperarCotizacionResult>(
        context,
        widget.beforeNavigate,
        widget.afterNavigate,
        (_) => const QuotationsScreen(),
      );
      if (result?.draftAvailable == true &&
          navigator.mounted &&
          ownerRoute?.isCurrent == true) {
        onOpenCaja?.call();
      }
    } finally {
      if (mounted) setState(() => _opening = false);
    }
  }

  @override
  Widget build(BuildContext context) => ListTile(
    leading: const Icon(Icons.request_quote_outlined),
    title: const Text('Cotizaciones'),
    onTap: _opening ? null : _open,
  );
}

/// Toda ruta del menú cruza la misma barrera de Caja, incluido un drawer
/// abierto programáticamente. El dueño de la navegación sobrevive al drawer.
Future<T?> _openMenuRoute<T>(
  BuildContext context,
  Future<bool> Function()? beforeNavigate,
  VoidCallback? afterNavigate,
  WidgetBuilder builder,
) async {
  final navigator = Navigator.of(context);
  final ownerRoute = ModalRoute.of(context);
  if (beforeNavigate != null && !await beforeNavigate()) return null;
  if (!context.mounted || !navigator.mounted) return null;
  if (Scaffold.of(context).isDrawerOpen) navigator.pop();
  await WidgetsBinding.instance.endOfFrame;
  if (!navigator.mounted || ownerRoute?.isCurrent != true) return null;
  try {
    return await navigator.push<T>(MaterialPageRoute(builder: builder));
  } finally {
    if (navigator.mounted && ownerRoute?.isCurrent == true) {
      afterNavigate?.call();
    }
  }
}
