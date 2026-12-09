class SelectSaleCustomerCommand {
  const SelectSaleCustomerCommand({
    required this.saleId,
    required this.expectedEventId,
    required this.clienteId,
    this.cardId,
    this.assignmentEventId,
  });
  final String saleId;
  final String? expectedEventId, clienteId, cardId, assignmentEventId;
}
