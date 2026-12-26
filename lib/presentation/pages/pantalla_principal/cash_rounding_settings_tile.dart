import 'package:flutter/material.dart';
import '../../../application/config/app_config.dart';
import '../../../application/config/app_config_controller.dart';
import '../../../application/config/app_config_store.dart';
import '../../../application/commands/local_command_context.dart';
import '../../../application/sync/cash_rounding_availability.dart';
import '../../../application/sync/projections/cash_projection_store.dart';
import '../../../core/di/injection.dart';

/// Elección local. Se congela en cada cobro, nunca se aplica retroactivamente.
class CashRoundingSettingsTile extends StatefulWidget {
  const CashRoundingSettingsTile({super.key});
  @override
  State<CashRoundingSettingsTile> createState() =>
      _CashRoundingSettingsTileState();
}

class _CashRoundingSettingsTileState extends State<CashRoundingSettingsTile> {
  bool _saving = false;
  Future<void> _save(bool enabled) async {
    setState(() => _saving = true);
    try {
      final config = getIt<AppConfigController>();
      final current = config.config;
      if (!current.cashEnabled) {
        throw StateError('Habilita primero Corte de caja.');
      }
      final session = await getIt<CashProjectionStore>().current(
        getIt<LocalCommandContext>().deviceId,
      );
      if (session != null) {
        throw StateError(
          'Cierra la caja de esta terminal antes de cambiar el redondeo.',
        );
      }
      if (enabled) {
        await getIt<CashRoundingAvailability>().requireServerSupport();
      }
      if (!identical(current, config.config) ||
          await getIt<CashProjectionStore>().current(
                getIt<LocalCommandContext>().deviceId,
              ) !=
              null) {
        throw StateError(
          'Cambió la configuración o se abrió una caja. Vuelve a revisar el ajuste.',
        );
      }
      final next = current.copyWith(cashRoundingEnabled: enabled);
      await getIt<AppConfigStore>().saveConfig(next);
      config.update(next);
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(e is StateError ? e.message : '$e')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    // Algunas vistas/pruebas usan Configuración sin inicializar la captura.
    if (!getIt.isRegistered<CashRoundingAvailability>()) {
      return const SizedBox.shrink();
    }
    final controller = getIt<AppConfigController>();
    return StreamBuilder<AppConfig>(
      stream: controller.changes,
      initialData: controller.config,
      builder: (context, snapshot) => SwitchListTile(
        contentPadding: EdgeInsets.zero,
        secondary: const Icon(Icons.price_change_outlined),
        title: const Text('Redondeo de ventas en efectivo'),
        subtitle: const Text(
          'Al peso más cercano: desde 50 centavos sube; menos de 50 baja. El corte muestra el ajuste por separado. Solo cambia en esta terminal y con la caja cerrada.',
        ),
        value: snapshot.data!.cashRoundingEnabled,
        onChanged: _saving || !snapshot.data!.cashEnabled ? null : _save,
      ),
    );
  }
}
