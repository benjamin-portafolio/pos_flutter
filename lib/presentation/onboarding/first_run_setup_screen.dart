import '../../application/recovery/empty_device_enrollment.dart';
import '../pages/recovery/recovery_access_tile.dart';
import 'package:flutter/material.dart';

import '../../application/backup/backup_service.dart';
import '../../application/config/app_config.dart';
import '../../application/config/app_config_controller.dart';
import '../../application/config/app_config_store.dart';
import '../../application/sync/sync_endpoint_config.dart';
import '../../application/sync/sync_endpoint_store.dart';
import '../../core/di/injection.dart';
import '../app/app_restart_scope.dart';
import '../pages/backup/file_backup_actions.dart';

class FirstRunSetupScreen extends StatefulWidget {
  const FirstRunSetupScreen({super.key});

  @override
  State<FirstRunSetupScreen> createState() => _FirstRunSetupScreenState();
}

class _FirstRunSetupScreenState extends State<FirstRunSetupScreen> {
  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _serverController;
  bool _downloading = false;
  bool _preferCurrentSnapshot = true;
  String? _downloadProgress;
  AppMode _mode = AppMode.standalone;
  bool _isSaving = false;
  bool _driveEnabled = false;
  bool _connectionFailed = false;
  bool _cashEnabled = AppConfig.initial.cashEnabled;
  bool _bankEnabled = AppConfig.initial.bankEnabled;

  @override
  void initState() {
    super.initState();
    final endpointConfig = getIt<SyncEndpointConfig>();
    _serverController = TextEditingController(text: endpointConfig.baseUrl);
  }

  @override
  void dispose() {
    _serverController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_isSaving && _mode == AppMode.serverSync) {
      return PopScope(
        canPop: false,
        child: Scaffold(
          appBar: AppBar(title: const Text('Sincronización inicial')),
          body: Center(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                const CircularProgressIndicator(),
                const SizedBox(height: 24),
                Text(
                  _downloading
                      ? (_downloadProgress ??
                            'Descargando y verificando la base inicial…')
                      : 'Preparando tus datos…',
                ),
              ],
            ),
          ),
        ),
      );
    }
    return Scaffold(
      appBar: AppBar(title: const Text('Configuracion inicial')),
      body: SafeArea(
        child: Form(
          key: _formKey,
          child: ListView(
            padding: const EdgeInsets.all(16),
            children: [
              RecoveryAccessTile(enabled: !_isSaving),
              const SizedBox(height: 16),
              Text(
                'Modo de operacion',
                style: Theme.of(context).textTheme.titleLarge,
              ),
              const SizedBox(height: 12),
              DropdownButtonFormField<AppMode>(
                initialValue: _mode,
                decoration: const InputDecoration(
                  border: OutlineInputBorder(),
                  labelText: 'Modo',
                  prefixIcon: Icon(Icons.settings_applications),
                ),
                items: AppMode.values
                    .map(
                      (mode) => DropdownMenuItem(
                        value: mode,
                        child: Text(mode.label),
                      ),
                    )
                    .toList(),
                onChanged: _isSaving
                    ? null
                    : (value) {
                        if (value == null) return;
                        setState(() => _mode = value);
                      },
              ),
              const SizedBox(height: 12),
              _ModeDescription(mode: _mode),
              const SizedBox(height: 20),
              Text('Caja', style: Theme.of(context).textTheme.titleMedium),
              const SizedBox(height: 12),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _cashEnabled,
                onChanged: _isSaving
                    ? null
                    : (value) => setState(() => _cashEnabled = value),
                title: const Text('Corte de caja'),
                subtitle: const Text(
                  'Permite abrir y cerrar caja en esta terminal. Con la caja '
                  'desactivada se puede vender en efectivo, pero esos importes '
                  'no suman a ninguna caja.',
                ),
                secondary: const Icon(Icons.point_of_sale),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                value: _bankEnabled,
                onChanged: _isSaving
                    ? null
                    : (value) => setState(() => _bankEnabled = value),
                title: const Text('Saldo en cuenta bancaria'),
                subtitle: const Text(
                  'Permite declarar el saldo que reporta el banco. No es '
                  'efectivo de cajón y no se suma al corte de caja.',
                ),
                secondary: const Icon(Icons.account_balance),
              ),
              const SizedBox(height: 20),
              Text(
                'Datos iniciales',
                style: Theme.of(context).textTheme.titleMedium,
              ),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: AppConfig.defaultBusinessName,
                enabled: false,
                decoration: InputDecoration(
                  border: OutlineInputBorder(),
                  labelText: 'Negocio',
                  prefixIcon: Icon(Icons.store),
                ),
              ),
              const SizedBox(height: 12),
              TextFormField(
                initialValue: AppConfig.defaultUserName,
                enabled: false,
                decoration: InputDecoration(
                  border: OutlineInputBorder(),
                  labelText: 'Usuario local',
                  prefixIcon: Icon(Icons.person),
                ),
              ),
              if (_mode == AppMode.serverSync) ...[
                const SizedBox(height: 20),
                Text(
                  'Servidor',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const SizedBox(height: 12),
                TextFormField(
                  controller: _serverController,
                  decoration: const InputDecoration(
                    border: OutlineInputBorder(),
                    hintText: '192.168.1.10:3000',
                    labelText: 'IP o URL del servidor',
                    prefixIcon: Icon(Icons.dns),
                  ),
                  keyboardType: TextInputType.url,
                  validator: _validarServidor,
                ),
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  title: const Text('Descargar base inicial del servidor'),
                  subtitle: const Text(
                    'En una instalación vacía, carga los datos actuales y después solo los cambios nuevos. Requiere un servidor compatible con el alta habilitada.',
                  ),
                  value: _preferCurrentSnapshot,
                  onChanged: _isSaving
                      ? null
                      : (value) =>
                            setState(() => _preferCurrentSnapshot = value),
                ),
              ],
              const SizedBox(height: 20),
              if (_mode == AppMode.standalone) ...[
                SwitchListTile(
                  contentPadding: EdgeInsets.zero,
                  value: _driveEnabled,
                  onChanged: _isSaving
                      ? null
                      : (value) => setState(() => _driveEnabled = value),
                  title: const Text('Usar Google Drive (opcional)'),
                  subtitle: const Text(
                    'Puedes iniciar sin cuenta y guardar respaldos desde archivo.',
                  ),
                  secondary: const Icon(Icons.cloud_upload_outlined),
                ),
                const SizedBox(height: 12),
                FileBackupActions(
                  enabled: !_isSaving,
                  initialConfig: AppConfig.initial.copyWith(
                    cashEnabled: _cashEnabled,
                    bankEnabled: _bankEnabled,
                  ),
                  onBusyChanged: (busy) => setState(() => _isSaving = busy),
                ),
              ],
              const SizedBox(height: 20),
              FilledButton.icon(
                onPressed: _isSaving ? null : _guardarConfiguracion,
                icon: _isSaving
                    ? const SizedBox.square(
                        dimension: 18,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : const Icon(Icons.check),
                label: Text(
                  _mode == AppMode.standalone && _driveEnabled
                      ? 'Conectar Drive y entrar'
                      : _connectionFailed
                      ? 'Reintentar'
                      : 'Guardar y entrar',
                ),
              ),
            ],
          ),
        ),
      ),
    );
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

  Future<void> _guardarConfiguracion() async {
    if (!(_formKey.currentState?.validate() ?? false)) return;

    setState(() {
      _isSaving = true;
      _connectionFailed = false;
    });

    try {
      final config = AppConfig.initial.copyWith(
        mode: _mode,
        setupCompleted: true,
        initialSyncPending: _mode == AppMode.serverSync,
        businessName: AppConfig.defaultBusinessName,
        userId: AppConfig.defaultUserId,
        userName: AppConfig.defaultUserName,
        authProvider: _mode == AppMode.standalone && _driveEnabled
            ? 'google'
            : AppConfig.defaultAuthProviderForMode(_mode),
        syncProvider: AppConfig.defaultSyncProviderForMode(_mode),
        backupProvider: _mode == AppMode.standalone && _driveEnabled
            ? BackupProvider.googleDrive
            : BackupProvider.none,
        cashEnabled: _cashEnabled,
        bankEnabled: _bankEnabled,
      );

      if (_mode == AppMode.serverSync) {
        final nextBaseUrl = SyncEndpointConfig.normalizeBaseUrl(
          _serverController.text,
        );
        final installed =
            getIt.isRegistered<EmptyDeviceEnrollment>() &&
            await getIt<EmptyDeviceEnrollment>().checkAndInstall(
              nextBaseUrl,
              mode: _mode,
              setupConfig: config,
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
          return;
        }
        await getIt<SyncEndpointStore>().saveBaseUrl(nextBaseUrl);
        getIt<SyncEndpointConfig>().updateFromInput(nextBaseUrl);

        await getIt<AppConfigStore>().saveConfig(config);
        getIt<AppConfigController>().update(config);
      } else if (_driveEnabled) {
        final result = await getIt<BackupService>().setupInitialLocalDatabase(
          config: config,
          interactiveAuth: true,
        );
        if (!result.didComplete) {
          if (!mounted) return;
          ScaffoldMessenger.of(
            context,
          ).showSnackBar(SnackBar(content: Text(_initialSetupMessage(result))));
          return;
        }
      } else {
        await getIt<AppConfigStore>().saveConfig(config);
        getIt<AppConfigController>().update(config);
      }

      if (!mounted) return;
      await AppRestartScope.restart(context);
    } catch (error) {
      if (!mounted) return;
      setState(() => _connectionFailed = _mode == AppMode.serverSync);
      final message = switch (error) {
        FormatException() => error.message,
        StateError() => error.message.toString(),
        _ => 'No se pudo completar la conexión. Vuelve a intentar.',
      };
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(SnackBar(content: Text(message)));
    } finally {
      if (mounted) {
        setState(() {
          _isSaving = false;
          _downloading = false;
          _downloadProgress = null;
        });
      }
    }
  }

  String _initialSetupMessage(InitialLocalDatabaseSetupResult result) {
    return switch (result.status) {
      InitialLocalDatabaseSetupStatus.restoredFromBackup =>
        'Respaldo restaurado.',
      InitialLocalDatabaseSetupStatus.createdAndBackedUp =>
        'Base local creada y respaldada.',
      InitialLocalDatabaseSetupStatus.skippedAuthUnavailable =>
        'No se pudo conectar Drive. Puedes desactivar la opción e iniciar sin cuenta.',
      InitialLocalDatabaseSetupStatus.skippedGoogleAccountMismatch =>
        'El respaldo remoto pertenece a otra cuenta Google.',
    };
  }
}

class _ModeDescription extends StatelessWidget {
  const _ModeDescription({required this.mode});

  final AppMode mode;

  @override
  Widget build(BuildContext context) {
    final text = switch (mode) {
      AppMode.standalone =>
        'SQLite local sera la fuente principal. No se inicia servidor, '
            'push, pull ni WebSocket.',
      AppMode.serverSync =>
        'La app seguira escribiendo primero en SQLite y despues intentara '
            'entregar eventos al servidor configurado.',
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
            Icon(
              mode == AppMode.standalone ? Icons.tablet_mac : Icons.cloud_sync,
            ),
            const SizedBox(width: 12),
            Expanded(child: Text(text)),
          ],
        ),
      ),
    );
  }
}
