import 'package:flutter/material.dart';
import '../../../domain/ventas/card_payment.dart';
import 'models/sale_draft_display.dart';

class CardPaymentBreakdown extends StatelessWidget {
  const CardPaymentBreakdown({
    required this.saleMinor,
    required this.payment,
    super.key,
  });
  final int saleMinor;
  final CardPayment payment;
  @override
  Widget build(BuildContext context) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        children: [
          for (final row in <(String, int)>[
            ('Importe de la venta', saleMinor),
            ('Extra por pago con tarjeta', payment.chargedMinor - saleMinor),
            ('Total a cobrar', payment.chargedMinor),
            (
              'Comisión del proveedor (${(payment.commissionBps / 100).toStringAsFixed(2)} %)',
              -payment.feeMinor,
            ),
            ('Neto estimado en cuenta', payment.netMinor),
          ])
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Expanded(child: Text(row.$1)),
                  const SizedBox(width: 12),
                  Text(
                    row.$2 < 0 ? '−${SaleDraftDisplay.money(row.$2.abs())}' : SaleDraftDisplay.money(row.$2),
                    style: const TextStyle(fontWeight: FontWeight.w600),
                  ),
                ],
              ),
            ),
        ],
      ),
    ),
  );
}
