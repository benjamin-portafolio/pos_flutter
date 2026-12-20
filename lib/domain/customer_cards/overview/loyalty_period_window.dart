/// Intervalo local de días y corte de consulta; no acepta operaciones futuras.
class LoyaltyPeriodWindow {
  const LoyaltyPeriodWindow({
    required this.start,
    required this.endExclusive,
    required this.asOf,
  });
  final DateTime start, endExclusive, asOf;
  bool contains(DateTime instant) =>
      !instant.isBefore(start) &&
      instant.isBefore(endExclusive) &&
      !instant.isAfter(asOf);
}
