import 'customer_card.dart';
import 'customer_card_snapshot.dart';

/// Tarjeta y diseño de emisión asociados a un cliente para consulta/reimpresión.
class AssignedCustomerCard {
  const AssignedCustomerCard({
    required this.clienteId,
    required this.batchId,
    required this.card,
    required this.snapshot,
    required this.active,
    required this.issuedEventId,
    required this.assignmentEventId,
    required this.issuanceStatus,
    required this.assignmentStatus,
  });

  final String clienteId, batchId;
  final CustomerCard card;
  final CustomerCardSnapshot snapshot;
  final bool active;
  final String? issuedEventId, assignmentEventId;
  final String? issuanceStatus, assignmentStatus;

  bool get canReprint =>
      active &&
      issuedEventId != null &&
      assignmentEventId != null &&
      issuanceStatus != null &&
      assignmentStatus != null &&
      !['conflict', 'rejected'].contains(issuanceStatus) &&
      !['conflict', 'rejected'].contains(assignmentStatus);
}
