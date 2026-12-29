import '../../device_names/this_device_screen.dart';
import '../../../application/device_names/device_names_resolver.dart';
import '../../../application/device_names/device_names_service.dart';
import '../../../application/device_names/device_names_runtime.dart';
import 'card_payment_settings_screen.dart';
import 'cash_rounding_settings_tile.dart';
import '../../app/app_restart_scope.dart';
import '../../../application/recovery/empty_device_enrollment.dart';
import '../recovery/recovery_access_tile.dart';
import 'package:flutter/material.dart';
import '../../../application/reports/reports_access_service.dart';
import '../informes/reports_access_settings_screen.dart';
import '../../../application/weighing/scale_gateway.dart';
import '../../../application/weighing/scale_session_service.dart';
import '../../../application/weighing/scale_settings_controller.dart';
import '../basculas/scale_settings_screen.dart';
import '../../../application/printing/printer_gateway.dart';
import '../../../application/printing/printer_settings_controller.dart';
import '../../../application/printing/ticket_print_service.dart';
import '../impresoras/printer_settings_screen.dart';

import '../../../application/commands/local_command_context.dart';
import '../../../application/config/app_config.dart';
import '../../../application/config/app_config_controller.dart';
import '../../../application/config/app_config_store.dart';
import '../../../application/sync/projections/cash_projection_store.dart';
import '../../../application/sync/sync_availability_monitor.dart';
import '../../../application/sync/sync_detection_settings_store.dart';
import '../../../application/sync/sync_endpoint_config.dart';
import '../../../application/sync/sync_endpoint_store.dart';
import '../../../application/sync/exceptions/sync_health_exception.dart';
import '../../../application/sync/exceptions/sync_preflight_exception.dart';
import '../../../application/sync/exceptions/sync_pull_exception.dart';
import '../../../application/sync/exceptions/sync_push_exception.dart';
import '../../../application/sync/models/sync_push_report.dart';
import '../../../application/sync/sync_orchestrator.dart';
import '../../../application/sync/sync_server_detection_config.dart';
import '../../../core/di/injection.dart';
import '../backup/backup_settings_page.dart';
import 'line_pricing_settings_tile.dart';
import '../../../application/sync/line_pricing_availability.dart';
import '../../../application/sync/sync_health_service.dart';

class SyncSettingsScreen extends StatefulWidget {
  const SyncSettingsScreen({super.key});

  @override
  State<SyncSettingsScreen> createState() => _SyncSettingsScreenState();
}

class _SyncSettingsScreenState extends State<SyncSettingsScreen> {
  final _formKey = GlobalKey<FormState>();
  late final AppConfigController _appConfigController;
  late final SyncEndpointConfig _endpointConfig;
  late final SyncEndpointStore _endpointStore;
  late final SyncDetectionSettingsStore _detectionSettingsStore;
  late final SyncServerDetectionConfig _serverDetectionConfig;
  late final SyncAvailabilityMonitor _availabilityMonitor;
  late final SyncOrchestrator _syncOrchestrator;
  late final TextEditingController _serverController;

  bool _savingBusiness = false;
  late final TextEditingController _businessController;
  bool _isSyncing = false;
  bool _checkingEndpoint = false;
  bool _downloading = false;
  bool _preferCurrentSnapshot = true;
  String? _downloadProgress;
  bool _isTestingConnection = false;
  bool _isSavingServer = false;
  bool _isSavingWifiDetection = false;
  bool _requireWifiForServerDetection = false;
  bool _isSavingCashEnabled = false;
  late bool _cashEnabled;
  bool _isSavingBankEnabled = false;
  late bool _bankEnabled;
  late final AppMode _mode;

  @override
  void initState() {
    super.initState();
    _appConfigController = getIt<AppConfigController>();
    _businessController = TextEditingController(
      text: _appConfigController.config.businessName,
    );
    _endpointConfig = getIt<SyncEndpointConfig>();
    _endpointStore = getIt<SyncEndpointStore>();
    _detectionSettingsStore = getIt<SyncDetectionSettingsStore>();
    _serverDetectionConfig = getIt<SyncServerDetectionConfig>();
    _availabilityMonitor = getIt<SyncAvailabilityMonitor>();
    _syncOrchestrator = getIt<SyncOrchestrator>();
    _serverController = TextEditingController(text: _endpointConfig.baseUrl);
    _requireWifiForServerDetection =
        _serverDetectionConfig.requireWifiForServerDetection;
    _cashEnabled = _appConfigController.config.cashEnabled;
    _bankEnabled = _appConfigController.config.bankEnabled;
    _mode = _appConfigController.mode;
  }

  @override
  void dispose() {
    _businessController.dispose();
    _serverController.dispose();
    super.dispose();
  }

  Future<void> _saveBusiness() async {
    if (_savingBusiness) return;
    final name = _businessController.text.trim();
    if (name.isEmpty || name.length > 160) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('Escribe un nombre comercial de 1 a 160 caracteres.'),
        ),
      );
      return;
    }
    setState(() => _savingBusiness = true);
    try {
      final next = _appConfigController.config.copyWith(businessName: name);
      await getIt<AppConfigStore>().saveConfig(next);
      _appConfigController.update(next);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Nombre comercial guardado.')),
        );
      }
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text('No se pudo guardar: $e')));
      }
    } finally {
      if (mounted) setState(() => _savingBusiness = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final settings = SafeArea(
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          Text('Configuracion', style: Theme.of(context).textTheme.titleLarge),
          RecoveryAccessTile(
            enabled:
                !_checkingEndpoint &&
                !_isSyncing &&
                !_isTestingConnection &&
                !_isSavingServer &&
                !_isSavingWifiDetection &&
                !_isSavingCashEnabled &&
                !_isSavingBankEnabled,
          ),
          const SizedBox(height: 16),
          _InstalledModeHeader(mode: _mode),
          const SizedBox(height: 12),
          _ModeSummary(mode: _mode),
          const SizedBox(height: 8),
          Text(
            'El modo de operacion queda fijo despues de la instalacion.',
            style: Theme.of(context).textTheme.bodySmall,
          ),
          const SizedBox(height: 20),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.devices_outlined),
            title: const Text('Este dispositivo'),
            subtitle: const Text('Nombre, modelo e ID de esta instalación.'),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => ThisDeviceScreen(
                  service: getIt<DeviceNamesService>(),
                  names: getIt<DeviceNamesResolver>(),
                  runtime: getIt<DeviceNamesRuntime>(),
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text('Datos locales', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          TextFormField(
            controller: _businessController,
            enabled: !_savingBusiness,
            maxLength: 160,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              labelText: 'Negocio',
              helperText: 'Nombre comercial local de esta instalación.',
              prefixIcon: Icon(Icons.store),
            ),
          ),
          Align(
            alignment: Alignment.centerLeft,
            child: FilledButton(
              onPressed: _savingBusiness ? null : _saveBusiness,
              child: const Text('Guardar nombre comercial'),
            ),
          ),
          const SizedBox(height: 12),
          TextFormField(
            initialValue: _appConfigController.config.userName,
            enabled: false,
            decoration: const InputDecoration(
              border: OutlineInputBorder(),
              labelText: 'Usuario local',
              prefixIcon: Icon(Icons.person),
            ),
          ),
          const SizedBox(height: 20),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.cloud_upload_outlined),
            title: const Text('Respaldos'),
            subtitle: Text(
              _mode == AppMode.standalone
                  ? _backupSubtitle(_appConfigController.config)
                  : 'Desactivado en modo servidor.',
            ),
            trailing: Chip(
              label: Text(
                _mode == AppMode.standalone ? 'Configurar' : 'Desactivado',
              ),
            ),
            onTap: _mode == AppMode.standalone
                ? () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => const BackupSettingsPage(),
                      ),
                    );
                  }
                : null,
          ),
          const SizedBox(height: 20),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.lock_outline),
            title: const Text('Contraseña de Informes'),
            subtitle: const Text(
              'Poner, cambiar o quitar la contraseña en este dispositivo.',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => ReportsAccessSettingsScreen(
                  service: getIt<ReportsAccessService>(),
                ),
              ),
            ),
          ),
          const SizedBox(height: 20),
          Text('Caja', style: Theme.of(context).textTheme.titleMedium),
          const SizedBox(height: 12),
          LinePricingSettingsTile(
            config: _appConfigController,
            store: () => getIt<AppConfigStore>(),
            endpoint: _endpointConfig,
            availability: () => getIt<LinePricingAvailability>(),
            health: () => getIt<SyncHealthService>(),
          ),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.point_of_sale),
            title: const Text('Corte de caja'),
            subtitle: const Text(
              'Si lo desactivas se puede vender en efectivo, pero esos importes '
              'no suman a ninguna caja. Solo cambia en esta terminal.',
            ),
            value: _cashEnabled,
            onChanged: _isSavingCashEnabled ? null : _actualizarCaja,
          ),
          const CashRoundingSettingsTile(),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            secondary: const Icon(Icons.account_balance),
            title: const Text('Saldo en cuenta bancaria'),
            subtitle: const Text(
              'Si lo desactivas no se puede declarar el saldo que reporta el '
              'banco. Lo ya declarado no se borra. Solo cambia en esta '
              'terminal.',
            ),
            value: _bankEnabled,
            onChanged: _isSavingBankEnabled ? null : _actualizarBanco,
          ),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.credit_card),
            title: const Text('Cobro con tarjeta'),
            subtitle: const Text(
              'Comisión del proveedor y cargo opcional al cliente.',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => const CardPaymentSettingsScreen(),
              ),
            ),
          ),
          const SizedBox(height: 16),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.print_outlined),
            title: const Text('Impresoras'),
            subtitle: const Text(
              'Perfiles Bluetooth, predeterminada y prueba local.',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => PrinterSettingsScreen(
                  controller: getIt<PrinterSettingsController>(),
                  gateway: getIt<PrinterGateway>(),
                  printService: getIt<TicketPrintService>(),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          ListTile(
            contentPadding: EdgeInsets.zero,
            leading: const Icon(Icons.scale_outlined),
            title: const Text('Básculas'),
            subtitle: const Text(
              'Perfiles, predeterminada y prueba de lectura local.',
            ),
            trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => ScaleSettingsScreen(
                  controller: getIt<ScaleSettingsController>(),
                  gateway: getIt<ScaleGateway>(),
                  service: getIt<ScaleSessionService>(),
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          if (_mode == AppMode.serverSync) ...[
            Text(
              'Sincronizacion',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 12),
            Form(
              key: _formKey,
              child: TextFormField(
                controller: _serverController,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  hintText: '192.168.1.10:3000',
                  labelText: 'IP o URL del servidor',
                  prefixIcon: Icon(Icons.dns),
                ),
                keyboardType: TextInputType.url,
                textInputAction: TextInputAction.done,
                validator: _validarServidor,
                onFieldSubmitted: (_) => _guardarServidor(),
              ),
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Descargar base inicial del servidor'),
              subtitle: const Text(
                'En una instalación vacía, carga los datos actuales y después solo los cambios nuevos. Requiere un servidor compatible con el alta habilitada.',
              ),
              value: _preferCurrentSnapshot,
              onChanged: _checkingEndpoint
                  ? null
                  : (value) => setState(() => _preferCurrentSnapshot = value),
            ),
            const SizedBox(height: 12),
            if (_checkingEndpoint)
              Text(
                _downloading
                    ? (_downloadProgress ??
                          'Descargando y verificando la base inicial…')
                    : 'Comprobando el servidor…',
              ),
            Text('URL actual: ${_endpointConfig.baseUrl}'),
            const SizedBox(height: 8),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              secondary: const Icon(Icons.wifi),
              title: const Text('Detectar servidor solo con WiFi'),
              value: _requireWifiForServerDetection,
              onChanged: _isSavingWifiDetection
                  ? null
                  : _actualizarDeteccionPorWifi,
            ),
            const SizedBox(height: 16),
            Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                FilledButton.icon(
                  onPressed: _checkingEndpoint || _isSavingServer
                      ? null
                      : _guardarServidor,
                  icon: _isSavingServer
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.save),
                  label: const Text('Aplicar'),
                ),
                OutlinedButton.icon(
                  onPressed: _checkingEndpoint || _isTestingConnection
                      ? null
                      : _probarConexion,
                  icon: _isTestingConnection
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.wifi_tethering),
                  label: const Text('Probar conexion'),
                ),
                OutlinedButton.icon(
                  onPressed: _checkingEndpoint || _isSyncing
                      ? null
                      : _sincronizarPendientes,
                  icon: _isSyncing
                      ? const SizedBox.square(
                          dimension: 18,
                          child: CircularProgressIndicator(strokeWidth: 2),
                        )
                      : const Icon(Icons.sync),
                  label: const Text('Enviar pendientes'),
                ),
              ],
            ),
          ],
        ],
      ),
    );
    return PopScope(canPop: !_checkingEndpoint, child: settings);
  }

  String _backupSubtitle(AppConfig config) {
    if (config.backupProvider != BackupProvider.googleDrive) {
      return 'Guardar y restaurar desde archivo. Drive opcional.';
    }
    if (config.googleUserEmail == null) {
      return 'Activo al conectar una cuenta Google.';
    }
    return 'Conectado: ${config.googleUserEmail}';
  }

  /// Cambia `cash_enabled` en la instalacion. Se rechaza mientras haya una
  /// sesion de caja abierta: la sesion en curso quedaria descrita por un ajuste
  /// que ya no la habilita.
  Future<void> _actualizarCaja(bool value) async {
    if (value == _cashEnabled) return;
    setState(() => _isSavingCashEnabled = true);
    try {
      final deviceId = getIt<LocalCommandContext>().deviceId;
      final session = await getIt<CashProjectionStore>().current(deviceId);
      if (session != null) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Cierra la caja de esta terminal antes de cambiar el ajuste.',
            ),
          ),
        );
        return;
      }

      final next = _appConfigController.config.copyWith(cashEnabled: value);
      await getIt<AppConfigStore>().saveConfig(next);
      _appConfigController.update(next);
      if (!mounted) return;
      setState(() => _cashEnabled = value);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            value
                ? 'Corte de caja habilitado en esta terminal.'
                : 'Corte de caja desactivado. El efectivo no sumara a ninguna caja.',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isSavingCashEnabled = false);
      }
    }
  }

  /// Cambia `bank_enabled` en la instalacion. A diferencia del ajuste de caja
  /// no hay estado en curso que incongruente: el hecho declarado es inmutable,
  /// asi que desactivar solo esconde la declaracion, nunca borra el saldo.
  Future<void> _actualizarBanco(bool value) async {
    if (value == _bankEnabled) return;
    setState(() => _isSavingBankEnabled = true);
    try {
      final next = _appConfigController.config.copyWith(bankEnabled: value);
      await getIt<AppConfigStore>().saveConfig(next);
      _appConfigController.update(next);
      if (!mounted) return;
      setState(() => _bankEnabled = value);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            value
                ? 'Saldo en cuenta habilitado en esta terminal.'
                : 'Saldo en cuenta desactivado. Lo ya declarado se conserva.',
          ),
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _isSavingBankEnabled = false);
      }
    }
  }

  String? _validarServidor(String? value) {
    if (_mode != AppMode.serverSync) return null;

    try {
      SyncEndpointConfig.normalizeBaseUrl(value ?? '');
      return null;
    } on FormatException catch (error) {
      return error.message;
    }
  }

  Future<void> _guardarServidor() async {
    setState(() => _isSavingServer = true);
    final saved = await _aplicarServidorActual();
    if (!mounted) return;

    if (saved) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text('Servidor aplicado: ${_endpointConfig.baseUrl}'),
        ),
      );
    }
    setState(() => _isSavingServer = false);
  }

  Future<void> _probarConexion() async {
    if (!await _aplicarServidorActual()) return;

    setState(() => _isTestingConnection = true);

    try {
      final result = await _syncOrchestrator.testConnection();
      if (!mounted) return;

      if (result.isAvailable) {
        _availabilityMonitor.markServerAvailable(
          latestServerSequence: result.latestServerSequence,
        );
      }

      final message = result.isAvailable
          ? 'Conexion OK: server_sequence ${result.latestServerSequence ?? 0}'
          : 'Servidor alcanzado, health invalido: ${result.failureMessage}';
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } on SyncHealthException catch (error) {
      _availabilityMonitor.markServerUnavailable(error.message);
      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.message)));
    } finally {
      if (mounted) {
        setState(() => _isTestingConnection = false);
      }
    }
  }

  Future<void> _sincronizarPendientes() async {
    if (!await _aplicarServidorActual()) return;

    setState(() {
      _isSyncing = true;
    });

    try {
      final report = await _syncOrchestrator.pushPendingEvents();
      if (report.total > 0) {
        _availabilityMonitor.markServerAvailable();
      }
      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(_mensajeReporte(report))));
    } on SyncPushException catch (error) {
      _availabilityMonitor.markServerUnavailable(error.message);
      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.message)));
    } on SyncPreflightException catch (error) {
      _availabilityMonitor.markServerUnavailable(error.message);
      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.message)));
    } on SyncPullException catch (error) {
      _availabilityMonitor.markServerUnavailable(error.message);
      if (!mounted) return;

      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(error.message)));
    } finally {
      if (mounted) {
        setState(() => _isSyncing = false);
      }
    }
  }

  String _mensajeReporte(SyncPushReport report) {
    if (report.total == 0) return 'No hay eventos pendientes.';

    final partes = <String>['${report.synced} sincronizados'];
    if (report.conflicts > 0) {
      partes.add('${report.conflicts} con conflicto');
    }
    if (report.rejected > 0) {
      partes.add('${report.rejected} rechazados');
    }
    if (report.pending > 0) {
      partes.add('${report.pending} pendientes');
    }

    return partes.join(', ');
  }

  Future<void> _actualizarDeteccionPorWifi(bool value) async {
    final previousValue = _requireWifiForServerDetection;
    setState(() {
      _requireWifiForServerDetection = value;
      _isSavingWifiDetection = true;
    });

    try {
      await _detectionSettingsStore.saveRequireWifiForServerDetection(value);
      _serverDetectionConfig.updateRequireWifiForServerDetection(value);
    } catch (_) {
      if (!mounted) return;

      setState(() {
        _requireWifiForServerDetection = previousValue;
      });
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No se pudo guardar la preferencia de WiFi.'),
        ),
      );
    } finally {
      if (mounted) {
        setState(() {
          _isSavingWifiDetection = false;
        });
      }
    }
  }

  Future<bool> _aplicarServidorActual() async {
    if (_checkingEndpoint) return false;
    if (_mode != AppMode.serverSync) return true;
    if (!(_formKey.currentState?.validate() ?? false)) return false;

    final nextBaseUrl = SyncEndpointConfig.normalizeBaseUrl(
      _serverController.text,
    );
    final previousBaseUrl = _endpointConfig.baseUrl;

    setState(() => _checkingEndpoint = true);
    try {
      final installed =
          getIt.isRegistered<EmptyDeviceEnrollment>() &&
          await getIt<EmptyDeviceEnrollment>().checkAndInstall(
            nextBaseUrl,
            mode: _mode,
            preferCurrentSnapshot: _preferCurrentSnapshot,
            onProgress: (received, total) {
              if (mounted) {
                setState(
                  () => _downloadProgress = received == total
                      ? 'Verificando e instalando la base inicial…'
                      : 'Descargando base inicial: ${(received / 1048576).toStringAsFixed(1)} de ${(total / 1048576).toStringAsFixed(1)} MB',
                );
              }
            },
            onDownloading: () {
              if (mounted) setState(() => _downloading = true);
            },
          );
      if (installed) {
        if (mounted) await AppRestartScope.restart(context);
        return false;
      }
      await _endpointStore.saveBaseUrl(nextBaseUrl);
    } catch (error) {
      if (mounted) {
        final message = switch (error) {
          FormatException() => error.message,
          StateError() => error.message.toString(),
          _ => 'No se pudo completar la conexión. Vuelve a intentar.',
        };
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
      return false;
    } finally {
      if (mounted) {
        setState(() {
          _checkingEndpoint = false;
          _downloading = false;
          _downloadProgress = null;
        });
      }
    }

    if (!mounted) return false;

    setState(() {
      _endpointConfig.updateFromInput(nextBaseUrl);
      _serverController.text = _endpointConfig.baseUrl;
    });

    if (_endpointConfig.baseUrl != previousBaseUrl) {
      _syncOrchestrator.stopRealtimeListener();
    }

    if (_appConfigController.mode == AppMode.serverSync) {
      _availabilityMonitor.requestServerCheck();
    }
    return true;
  }
}

class _InstalledModeHeader extends StatelessWidget {
  const _InstalledModeHeader({required this.mode});

  final AppMode mode;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      contentPadding: EdgeInsets.zero,
      leading: Icon(
        mode == AppMode.standalone ? Icons.tablet_mac : Icons.cloud_sync,
      ),
      title: const Text('Modo de operacion'),
      subtitle: Text(mode.label),
      trailing: const Chip(label: Text('Instalado')),
    );
  }
}

class _ModeSummary extends StatelessWidget {
  const _ModeSummary({required this.mode});

  final AppMode mode;

  @override
  Widget build(BuildContext context) {
    final icon = mode == AppMode.standalone
        ? Icons.tablet_mac
        : Icons.cloud_sync;
    final text = switch (mode) {
      AppMode.standalone =>
        'Modo local: SQLite es la fuente principal y no se intenta conectar '
            'con servidor.',
      AppMode.serverSync =>
        'Modo servidor: la app escribe localmente y luego entrega eventos '
            'por preflight, push y pull.',
    };

    return DecoratedBox(
      decoration: BoxDecoration(
        border: Border.all(color: Theme.of(context).dividerColor),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Row(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Icon(icon),
            const SizedBox(width: 12),
            Expanded(child: Text(text)),
          ],
        ),
      ),
    );
  }
}
