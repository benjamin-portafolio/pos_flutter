import 'package:flutter/material.dart';
import '../../../application/config/app_config_controller.dart';
import '../../../application/config/app_config_store.dart';
import '../../../application/sync/card_payment_availability.dart';
import '../../../application/sync/sync_health_service.dart';
import '../../../core/di/injection.dart';
import '../../../domain/ventas/card_payment.dart';
import '../caja/card_payment_breakdown.dart';

class CardPaymentSettingsScreen extends StatefulWidget {
  const CardPaymentSettingsScreen({
    this.config,
    this.store,
    this.availability,
    this.health,
    super.key,
  });
  final AppConfigController? config;
  final AppConfigStore? store;
  final CardPaymentAvailability? availability;
  final SyncHealthService? health;
  @override
  State<CardPaymentSettingsScreen> createState() =>
      _CardPaymentSettingsScreenState();
}

class _CardPaymentSettingsScreenState extends State<CardPaymentSettingsScreen> {
  late final _config = widget.config ?? getIt<AppConfigController>();
  late final _rate = TextEditingController(
    text: _config.config.cardCommissionBps == null
        ? ''
        : (_config.config.cardCommissionBps! / 100).toStringAsFixed(2),
  );
  final _form = GlobalKey<FormState>();
  late bool _enabled = _config.config.cardPaymentsEnabled;
  late bool _charge = _config.config.cardChargeCustomer;
  bool _saving = false;
  int? get _bps {
    final text = _rate.text.trim().replaceAll(',', '.');
    if (!RegExp(r'^\d{1,2}(\.\d{1,2})?$').hasMatch(text)) return null;
    final parts = text.split('.');
    return int.parse(parts[0]) * 100 +
        (parts.length == 1 ? 0 : int.parse(parts[1].padRight(2, '0')));
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    setState(() => _saving = true);
    final mode = _config.mode;
    try {
      if (_enabled && _config.config.isServerSync) {
        final availability =
            widget.availability ?? getIt<CardPaymentAvailability>();
        try {
          await availability.requireServerSupport();
        } on StateError {
          final result = await (widget.health ?? getIt<SyncHealthService>())
              .check();
          if (!result.isAvailable) {
            throw StateError(
              'No se pudo comprobar el servidor. Revisa la conexión.',
            );
          }
          await availability.requireServerSupport();
        }
      }
      if (mode != _config.mode) {
        throw StateError('Cambió el modo de operación. Revisa los ajustes.');
      }
      final next = _config.config.copyWith(
        cardPaymentsEnabled: _enabled,
        cardCommissionBps: _bps,
        cardChargeCustomer: _charge,
      );
      await (widget.store ?? getIt<AppConfigStore>()).saveConfig(next);
      _config.update(next);
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Configuración de tarjeta guardada.')),
        );
        Navigator.pop(context);
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is StateError
                  ? error.message
                  : 'No se pudo guardar: $error',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    _rate.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: Scaffold(
      appBar: AppBar(title: const Text('Cobro con tarjeta')),
      body: Form(
        key: _form,
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              title: const Text('Aceptar pagos con tarjeta'),
              value: _enabled,
              onChanged: _saving ? null : (v) => setState(() => _enabled = v),
            ),
            const ListTile(
              contentPadding: EdgeInsets.zero,
              leading: Icon(Icons.account_balance_outlined),
              title: Text('Cuenta bancaria actual'),
              subtitle: Text('Misma cuenta que recibe las transferencias.'),
            ),
            const SizedBox(height: 16),
            TextFormField(
              key: const Key('card_commission_input'),
              controller: _rate,
              enabled: !_saving,
              keyboardType: const TextInputType.numberWithOptions(
                decimal: true,
              ),
              decoration: const InputDecoration(
                labelText: 'Comisión del proveedor',
                suffixText: '%',
                helperText: 'De 0 a 99.99 %. Solo cambia en esta terminal.',
                border: OutlineInputBorder(),
              ),
              onChanged: (_) => setState(() {}),
              validator: (_) =>
                  _bps == null && (_enabled || _rate.text.trim().isNotEmpty)
                  ? 'Captura un porcentaje entre 0 y 99.99, con hasta dos decimales.'
                  : null,
            ),
            const SizedBox(height: 16),
            SwitchListTile(
              key: const Key('card_charge_customer'),
              contentPadding: EdgeInsets.zero,
              title: const Text('Cobrar comisión al cliente'),
              subtitle: const Text(
                'Desactivado por defecto: el negocio absorbe la comisión.',
              ),
              value: _charge,
              onChanged: _saving ? null : (v) => setState(() => _charge = v),
            ),
            if (_bps != null) ...[
              const SizedBox(height: 16),
              const Text(r'Vista previa · venta de $200.00'),
              CardPaymentBreakdown(
                saleMinor: 20000,
                payment: CardPayment.calculate(
                  saleMinor: 20000,
                  commissionBps: _bps!,
                  chargeCustomer: _charge,
                ),
              ),
            ],
            const SizedBox(height: 16),
            FilledButton(
              onPressed: _saving ? null : _save,
              child: Text(_saving ? 'Guardando…' : 'Guardar configuración'),
            ),
          ],
        ),
      ),
    ),
  );
}
