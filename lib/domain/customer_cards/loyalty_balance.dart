import 'loyalty_calculator.dart';

class LoyaltyBalance {
  const LoyaltyBalance({
    required this.available,
    required this.pending,
    required this.blocked,
  });
  final BigInt available, pending, blocked;
  String get availableText => LoyaltyCalculator.display(available);
  String get pendingText => LoyaltyCalculator.display(pending);
  String get blockedText => LoyaltyCalculator.display(blocked);
}
