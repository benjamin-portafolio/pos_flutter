/// Frozen sale quantity, amount and known cost, independent of persistence.
class LoyaltyLine {
  const LoyaltyLine({
    required this.id,
    required this.quantity,
    required this.totalMinor,
    required this.costMinor,
  });
  final String id;
  final int quantity, totalMinor;
  final BigInt? costMinor;
}
