/// Current ownership; the client owns points independently of this card.
class CustomerCardAssignment {
  const CustomerCardAssignment({
    required this.cardId,
    required this.code,
    required this.issuedEventId,
    this.clienteId,
    this.assignmentEventId,
  });
  final String cardId, code, issuedEventId;
  final String? clienteId, assignmentEventId;
}
