import '../payloads/supplier_order_draft_saved_payload.dart';

/// Lectura de la bitácora para diagnóstico, independiente de Drift.
/// Conserva el contenido original incluso si no se puede decodificar.
class SyncQueueEntry {
  const SyncQueueEntry({
    required this.eventId,
    required this.eventType,
    required this.aggregateType,
    required this.aggregateId,
    required this.createdAtLocal,
    required this.localSequence,
    required this.deliveryStatus,
    required this.applicationStatus,
    required this.payloadJson,
    this.reason,
    this.waitingForEventIds = const [],
    this.inspectionError,
    this.supplierOrderDocument,
  });

  final String eventId;
  final String eventType;
  final String aggregateType;
  final String aggregateId;
  final DateTime createdAtLocal;
  final int localSequence;
  final String deliveryStatus;
  final String applicationStatus;
  final String payloadJson;
  final String? reason;
  final List<String> waitingForEventIds;
  final String? inspectionError;

  /// Documento propio o antecedente exacto del evento, no el estado vigente.
  final SupplierOrderDraftSavedPayload? supplierOrderDocument;

  bool get requiresAttention =>
      applicationStatus == 'failed' ||
      deliveryStatus == 'conflict' ||
      deliveryStatus == 'rejected';
}
