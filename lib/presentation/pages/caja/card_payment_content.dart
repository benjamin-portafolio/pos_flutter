import 'package:flutter/material.dart';
import '../../../domain/ventas/card_payment.dart';
import 'card_payment_breakdown.dart';
import 'models/sale_draft_display.dart';

class CardPaymentContent extends StatefulWidget {
  const CardPaymentContent({
    required this.totalMinor,
    required this.payment,
    required this.processing,
    required this.enabled,
    required this.onConfirm,
    super.key,
  });
  final int totalMinor;
  final CardPayment? payment;
  final bool processing, enabled;
  final ValueChanged<String> onConfirm;
  @override
  State<CardPaymentContent> createState() => _CardPaymentContentState();
}

class _CardPaymentContentState extends State<CardPaymentContent> {
  final _reference = TextEditingController();
  final _form = GlobalKey<FormState>();
  @override
  void dispose() {
    _reference.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final payment = widget.payment;
    if (payment == null) {
      return ListView(
        key: const Key('card_payment_content'),
        padding: const EdgeInsets.all(24),
        children: const [
          Icon(Icons.credit_card_outlined, size: 48),
          SizedBox(height: 16),
          Text(
            'Configura y activa el cobro con tarjeta en Configuración → Caja → Cobro con tarjeta.',
          ),
        ],
      );
    }
    return Form(
      key: _form,
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Expanded(
            child: ListView(
              key: const Key('card_payment_content'),
              padding: const EdgeInsets.all(16),
              children: [
                CardPaymentBreakdown(
                  saleMinor: widget.totalMinor,
                  payment: payment,
                ),
                const ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: Icon(Icons.account_balance_outlined),
                  title: Text('Cuenta bancaria actual'),
                  subtitle: Text(
                    'El neto se suma al saldo estimado de la misma cuenta que las transferencias.',
                  ),
                ),
                TextFormField(
                  key: const Key('card_reference_input'),
                  controller: _reference,
                  enabled: !widget.processing,
                  maxLines: 3,
                  decoration: const InputDecoration(
                    labelText: 'Referencia o autorización (opcional)',
                    helperText: 'Hasta 500 caracteres',
                  ),
                  validator: (s) => (s?.trim().length ?? 0) > 500
                      ? 'La referencia admite hasta 500 caracteres.'
                      : null,
                ),
                const SizedBox(height: 16),
                const Text(
                  'Confirma después de que la terminal bancaria autorice el cobro.',
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(12),
            child: FilledButton(
              key: const Key('confirm_card_payment'),
              onPressed: widget.processing || !widget.enabled
                  ? null
                  : () {
                      if (_form.currentState!.validate()) {
                        widget.onConfirm(_reference.text);
                      }
                    },
              child: Text(
                widget.processing
                    ? 'Registrando…'
                    : 'Confirmar cobro de ${SaleDraftDisplay.money(payment.chargedMinor)}',
              ),
            ),
          ),
        ],
      ),
    );
  }
}
