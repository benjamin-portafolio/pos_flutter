import '../loyalty_balance.dart';

class LoyaltyCustomerRank {
  const LoyaltyCustomerRank({
    required this.customerId,
    required this.nombre,
    required this.telefono,
    required this.purchases,
    required this.netMinor,
    required this.generatedAtoms,
    required this.currentBalance,
    required this.lastPurchaseAt,
    required this.position,
  });
  final String customerId, nombre;
  final String? telefono;
  final int purchases;

  /// Puesto en todo el ranking ordenado, anterior a búsqueda y paginación.
  final int position;
  final BigInt netMinor, generatedAtoms;
  final LoyaltyBalance currentBalance;
  final DateTime lastPurchaseAt;
}
