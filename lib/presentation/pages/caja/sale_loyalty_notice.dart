import 'package:flutter/material.dart';
import '../../../core/di/injection.dart';
import '../../../application/sync/projections/customer_loyalty_store.dart';
import '../../../domain/customer_cards/loyalty_calculator.dart';

/// A read failure after a committed sale must never report a failed checkout.
class SaleLoyaltyNotice {
  static Future<void> show(
    BuildContext context,
    String saleId,
    String? clienteId,
  ) async {
    if (clienteId == null || !getIt.isRegistered<CustomerLoyaltyStore>()) {
      return;
    }
    try {
      final rows = await getIt<CustomerLoyaltyStore>()
          .watchMovements(clienteId)
          .first
          .timeout(const Duration(seconds: 2));
      final earned = rows
          .where((r) => r['sale_id'] == saleId && r['kind'] == 'earn')
          .firstOrNull;
      if (earned == null || !context.mounted) return;
      final balance = rows
          .where((r) => r['state'] == 'available')
          .fold(
            BigInt.zero,
            (n, r) => n + BigInt.parse(r['points_atoms'] as String),
          );
      final state = switch (earned['state']) {
        'available' => 'ganados',
        'credit_pending' => 'pendientes de liquidación',
        _ => 'en revisión',
      };
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            '${LoyaltyCalculator.display(BigInt.parse(earned['points_atoms'] as String))} puntos $state · saldo disponible ${LoyaltyCalculator.display(balance)}${earned['partial_cost'] == true ? ' · cálculo parcial' : ''}',
          ),
        ),
      );
    } catch (_) {
      if (context.mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'Venta confirmada. Consulta los puntos en la ficha del cliente.',
            ),
          ),
        );
      }
    }
  }
}
