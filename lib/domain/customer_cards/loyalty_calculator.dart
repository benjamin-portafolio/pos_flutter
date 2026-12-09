/// Exact points: one atom is 1/100,000,000 point (centavos × rate_micros).
/// Historical costs and cumulative returns avoid floating point and rounding drift.
class LoyaltyCalculator {
  static final atomsPerPoint = BigInt.from(100000000);
  static BigInt cost({
    required int costMinor,
    required int quantity,
    required int reference,
  }) =>
      (BigInt.from(costMinor) * BigInt.from(quantity) * BigInt.two +
          BigInt.from(reference)) ~/
      (BigInt.from(reference) * BigInt.two);
  static BigInt points(BigInt marginMinor, int rateMicros) =>
      marginMinor.isNegative
      ? BigInt.zero
      : marginMinor * BigInt.from(rateMicros);
  static String display(BigInt atoms) {
    final n = atoms.abs();
    final whole = n ~/ atomsPerPoint;
    final fraction = (n % atomsPerPoint)
        .toString()
        .padLeft(8, '0')
        .replaceFirst(RegExp(r'0+$'), '');
    return '${atoms.isNegative ? '-' : ''}$whole${fraction.isEmpty ? '' : '.$fraction'}';
  }
}
