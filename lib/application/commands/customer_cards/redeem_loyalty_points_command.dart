/// One confirmed benefit. Reusing id retries the same redemption.
class RedeemLoyaltyPointsCommand {
  const RedeemLoyaltyPointsCommand({
    required this.id,
    required this.clienteId,
    required this.expectedProgramEventId,
  });
  final String id, clienteId, expectedProgramEventId;
}
