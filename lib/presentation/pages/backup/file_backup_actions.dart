import 'package:flutter/material.dart';

import '../../../application/backup/file_backup_service.dart';
import '../../../application/config/app_config.dart';
import '../../../application/config/app_config_controller.dart';
import '../../../core/di/injection.dart';
import '../../app/app_restart_scope.dart';

class FileBackupActions extends StatefulWidget {
  const FileBackupActions({
    super.key,
    this.initialConfig,
    this.onBusyChanged,
    this.enabled = true,
  });

  final bool enabled;
  final AppConfig? initialConfig;
  final ValueChanged<bool>? onBusyChanged;

  @override
  State<FileBackupActions> createState() => _FileBackupActionsState();
}

class _FileBackupActionsState extends State<FileBackupActions> {
  bool _busy = false;

  Future<void> _run({required bool restore}) async {
    if (_busy || !widget.enabled) return;
    setState(() => _busy = true);
    widget.onBusyChanged?.call(true);
    var servicesStopped = false;
    var restored = false;
    final config = getIt<AppConfigController>().config;
    try {
      final service = getIt<FileBackupService>();
      if (restore) {
        final file = await service.selectBackup();
        if (file == null || !mounted) return;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (context) => AlertDialog(
            title: const Text('¿Restaurar respaldo?'),
            content: const Text(
              'Se reemplazarán los datos locales por los del archivo. '
              'Los cambios posteriores al respaldo se perderán. '
              'Guarda un respaldo actual antes de continuar.',
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(context, false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(context, true),
                child: const Text('Restaurar'),
              ),
            ],
          ),
        );
        if (confirmed != true) return;
        await stopConfiguredRuntimeServices(config);
        servicesStopped = true;
        await service.restoreBackup(file, initialConfig: widget.initialConfig);
        restored = true;
        if (mounted) await AppRestartScope.restart(context);
      } else {
        if (await service.saveBackup() && mounted) {
          _notice('Respaldo guardado.');
        }
      }
    } catch (error) {
      if (mounted) {
        final detail = error is FormatException
            ? error.message
            : error is StateError
            ? error.message
            : 'Verifica el archivo y vuelve a intentar.';
        _notice(
          'No se pudo ${restore ? 'restaurar' : 'guardar'} el respaldo. $detail',
        );
      }
    } finally {
      if (servicesStopped && !restored) {
        await startConfiguredRuntimeServices(config);
      }
      if (mounted) {
        setState(() => _busy = false);
        widget.onBusyChanged?.call(false);
      }
    }
  }

  void _notice(String message) => ScaffoldMessenger.of(
    context,
  ).showSnackBar(SnackBar(content: Text(message)));

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_busy,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.initialConfig == null) ...[
          FilledButton.icon(
            onPressed: _busy || !widget.enabled
                ? null
                : () => _run(restore: false),
            icon: const Icon(Icons.save_alt),
            label: const Text('Guardar respaldo'),
          ),
          const SizedBox(height: 12),
        ],
        OutlinedButton.icon(
          onPressed: _busy || !widget.enabled
              ? null
              : () => _run(restore: true),
          icon: const Icon(Icons.folder_open),
          label: const Text('Restaurar desde archivo'),
        ),
        if (_busy)
          const Padding(
            padding: EdgeInsets.all(12),
            child: LinearProgressIndicator(),
          ),
      ],
    ),
  );
}
