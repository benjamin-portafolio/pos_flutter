import 'package:flutter/material.dart';
import '../../../application/config/app_config.dart';
import '../../../application/config/app_config_controller.dart';
import '../../../application/config/app_config_store.dart';
import '../../../application/sync/line_pricing_availability.dart';
import '../../../application/sync/sync_endpoint_config.dart';
import '../../../application/sync/sync_health_service.dart';

/// Preferencia local. La activación remota exige soporte y confirmación explícita.
class LinePricingSettingsTile extends StatefulWidget {
  const LinePricingSettingsTile({
    required this.config,
    required this.store,
    required this.endpoint,
    required this.availability,
    required this.health,
    super.key,
  });
  final AppConfigController config;
  final AppConfigStore Function() store;
  final SyncEndpointConfig endpoint;
  final LinePricingAvailability Function() availability;
  final SyncHealthService Function() health;

  @override
  State<LinePricingSettingsTile> createState() =>
      _LinePricingSettingsTileState();
}

class _LinePricingSettingsTileState extends State<LinePricingSettingsTile> {
  bool _saving = false;

  Future<bool> _confirmReaders(String server) async {
    var confirmed = false;
    return await showDialog<bool>(
          context: context,
          builder: (context) => StatefulBuilder(
            builder: (context, update) => AlertDialog(
              title: const Text('Activar edición de precios'),
              content: SingleChildScrollView(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text('Servidor: $server'),
                    const SizedBox(height: 12),
                    const Text(
                      'Todos los equipos que comparten estas ventas deben estar '
                      'actualizados para leer precios por partida.',
                    ),
                    CheckboxListTile(
                      contentPadding: EdgeInsets.zero,
                      value: confirmed,
                      onChanged: (value) =>
                          update(() => confirmed = value == true),
                      title: const Text(
                        'Confirmo que todos los equipos están actualizados.',
                      ),
                      controlAffinity: ListTileControlAffinity.leading,
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  onPressed: () => Navigator.pop(context, false),
                  child: const Text('Cancelar'),
                ),
                FilledButton(
                  onPressed: confirmed
                      ? () => Navigator.pop(context, true)
                      : null,
                  child: const Text('Activar'),
                ),
              ],
            ),
          ),
        ) ??
        false;
  }

  Future<void> _change(bool enabled) async {
    if (_saving) return;
    setState(() => _saving = true);
    final mode = widget.config.mode;
    final endpoint = widget.endpoint.baseUrl;
    try {
      if (enabled && mode == AppMode.serverSync) {
        final health = await widget.health().check();
        if (!health.isAvailable) {
          throw StateError(
            'No se pudo comprobar el servidor. Inténtalo de nuevo.',
          );
        }
        await widget.availability().requireServerSupport();
        if (!mounted) return;
        if (!await _confirmReaders(endpoint)) return;
      }
      if (mode != widget.config.mode ||
          (mode == AppMode.serverSync && endpoint != widget.endpoint.baseUrl)) {
        throw StateError(
          'Cambió el servidor. Revisa el ajuste y vuelve a intentarlo.',
        );
      }
      final next = widget.config.config.copyWith(
        linePriceEditingEnabled: enabled,
        linePricingReadersEndpoint: enabled && mode == AppMode.serverSync
            ? endpoint
            : null,
      );
      await widget.store().saveConfig(next);
      widget.config.update(next);
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            enabled
                ? 'Edición de precios activada. En Caja, pulsa el precio de una partida.'
                : 'Edición de precios desactivada. Las ventas guardadas se conservan.',
          ),
        ),
      );
    } catch (error) {
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            error is StateError
                ? error.message
                : 'No se pudo guardar la edición de precios: $error',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => StreamBuilder<AppConfig>(
    stream: widget.config.changes,
    initialData: widget.config.config,
    builder: (context, snapshot) {
      final config = snapshot.data!;
      final active =
          config.linePriceEditingEnabled &&
          (config.isStandalone ||
              config.linePricingReadersEndpoint == widget.endpoint.baseUrl);
      return SwitchListTile(
        key: const Key('line_price_editing_setting'),
        contentPadding: EdgeInsets.zero,
        secondary: const Icon(Icons.price_change_outlined),
        title: const Text('Edición de precios por partida'),
        subtitle: const Text(
          'Permite elegir precio normal, oferta u otro precio al pulsar el precio '
          'en Caja. Solo cambia en esta terminal.',
        ),
        value: active,
        onChanged: _saving ? null : _change,
      );
    },
  );
}
