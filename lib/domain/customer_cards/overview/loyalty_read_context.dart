/// Los datos siempre son locales; una recepción no garantiza saldo global.
class LoyaltyReadContext {
  const LoyaltyReadContext({
    required this.serverSync,
    required this.observedAt,
    required this.lastFullPullAt,
  });
  final bool serverSync;
  final DateTime observedAt;

  /// Ausente en standalone. Pertenece al full_pull de esta base/origen vigente.
  final DateTime? lastFullPullAt;
}
