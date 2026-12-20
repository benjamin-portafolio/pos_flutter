import '../loyalty_balance.dart';
import 'loyalty_points_average.dart';

class LoyaltyOverviewMetrics {
  const LoyaltyOverviewMetrics({
    required this.registeredCustomers,
    required this.earningCustomers,
    required this.generatedAtoms,
    required this.evaluatedPurchases,
    required this.readyCustomers,
    required this.redeemedAtoms,
    required this.redemptions,
    required this.currentBalance,
  });
  final int registeredCustomers,
      earningCustomers,
      evaluatedPurchases,
      redemptions;

  /// Null significa que no hay meta vigente, distinto de cero elegibles.
  final int? readyCustomers;
  final BigInt generatedAtoms, redeemedAtoms;
  final LoyaltyBalance currentBalance;
  LoyaltyPointsAverage? get average => evaluatedPurchases == 0
      ? null
      : LoyaltyPointsAverage(
          numeratorAtoms: generatedAtoms,
          denominatorPurchases: BigInt.from(evaluatedPurchases),
        );
}
