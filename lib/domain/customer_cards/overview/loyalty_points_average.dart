/// Razón exacta de átomos por compra, sin redondear hasta presentación.
class LoyaltyPointsAverage {
  const LoyaltyPointsAverage({
    required this.numeratorAtoms,
    required this.denominatorPurchases,
  });
  final BigInt numeratorAtoms, denominatorPurchases;
}
