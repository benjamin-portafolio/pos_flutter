import 'caja_cerrada_payload.dart';
import 'categoria_financiera_creada_payload.dart';
import 'inventory_movement_payload.dart';

class CajaCompartidaActualizadaPayload {
  CajaCompartidaActualizadaPayload({
    required this.openingEventId,
    required this.action,
    List<String> eventIds = const [],
    this.close,
    this.proposalId,
    String? reason,
  }) : eventIds = List.unmodifiable([...eventIds]..sort()),
       reason = financialOptionalText(reason, 'reason', 500) {
    InventoryMovementPayload.requiredUuidV4(openingEventId, 'opening_event_id');
    if (![
      'subscribe',
      'finish',
      'propose',
      'reconcile',
      'exception',
    ].contains(action)) {
      throw const FormatException('Acción de caja compartida inválida.');
    }
    for (final id in eventIds) {
      InventoryMovementPayload.requiredUuidV4(id, 'event_ids');
    }
    if (eventIds.length > 100000 || eventIds.toSet().length != eventIds.length) {
      throw const FormatException('Evidencia de fin inválida.');
    }
    if (['propose', 'reconcile', 'exception'].contains(action) !=
        (close != null)) {
      throw const FormatException('Falta o sobra el conteo.');
    }
    if (['reconcile', 'exception'].contains(action) != (proposalId != null)) {
      throw const FormatException('Selecciona un corte provisional.');
    }
    if (proposalId != null) {
      InventoryMovementPayload.requiredUuidV4(proposalId!, 'proposal_id');
    }
    if (action == 'exception' && this.reason == null) {
      throw const FormatException('El cierre excepcional requiere motivo.');
    }
    if (close != null && close!.openingEventId != openingEventId) {
      throw const FormatException('El corte corresponde a otra apertura.');
    }
  }
  static const aggregateType = 'cash_session',
      eventType = 'caja_compartida_actualizada';
  final String openingEventId, action;
  final List<String> eventIds;
  final CajaCerradaPayload? close;
  final String? proposalId, reason;
  List<String> get dependencyEventIds => {
    openingEventId,
    ...eventIds,
    ...?close?.dependencyEventIds,
    ?proposalId,
  }.toList();
  factory CajaCompartidaActualizadaPayload.fromJson(Map<String, Object?> p) =>
      CajaCompartidaActualizadaPayload(
        openingEventId: p['opening_event_id'] as String,
        action: p['action'] as String,
        eventIds: List<String>.from(p['event_ids'] as List? ?? []),
        close: p['close'] == null
            ? null
            : CajaCerradaPayload.fromJson(
                Map<String, Object?>.from(p['close'] as Map),
              ),
        proposalId: p['proposal_id'] as String?,
        reason: p['reason'] as String?,
      );
  Map<String, Object?> toJson() => {
    'opening_event_id': openingEventId,
    'action': action,
    'event_ids': eventIds,
    'close': close?.toJson(),
    'proposal_id': proposalId,
    'reason': reason,
  };
}
