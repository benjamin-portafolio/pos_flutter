class IssueCustomerCardsCommand {
  const IssueCustomerCardsCommand({
    required this.intentId,
    required this.count,
    required this.paper,
    required this.businessName,
  });
  final String intentId, paper, businessName;
  final int count;
}
