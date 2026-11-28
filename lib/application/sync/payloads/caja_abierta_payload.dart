import 'inventory_movement_payload.dart';
import 'categoria_financiera_creada_payload.dart';
import 'movimiento_financiero_registrado_payload.dart';

class CajaAbiertaPayload {
  CajaAbiertaPayload({
    required this.openingMinor,
    required this.openedAtMs,
    this.previousCloseEventId,
    String? sharedName,
    this.releaseEventIds = const [],
  }) : sharedName = financialOptionalText(sharedName, 'shared_name', 100) {
    for (final id in releaseEventIds) {
      InventoryMovementPayload.requiredUuidV4(id, 'release_event_ids');
    }
    if (releaseEventIds.length > 2 ||
        releaseEventIds.toSet().length != releaseEventIds.length) {
      throw const FormatException('Liberación de caja inválida.');
    }
    cashNonnegative(openingMinor);
    financialOccurredAtMs(openedAtMs);
    if (previousCloseEventId != null) {
      InventoryMovementPayload.requiredUuidV4(
        previousCloseEventId!,
        'previous_close_event_id',
      );
    }
  }
  static const aggregateType = 'cash_session', eventType = 'caja_abierta';
  final int openingMinor, openedAtMs;
  final String? previousCloseEventId, sharedName;
  final List<String> releaseEventIds;
  List<String> get dependencyEventIds =>
      {?previousCloseEventId, ...releaseEventIds}.toList();
  factory CajaAbiertaPayload.fromJson(Map<String, Object?> p) =>
      CajaAbiertaPayload(
        openingMinor: p['opening_minor'] as int,
        openedAtMs: p['opened_at_ms'] as int,
        previousCloseEventId: p['previous_close_event_id'] as String?,
        sharedName: p['shared_name'] as String?,
        releaseEventIds: List<String>.from(
          p['release_event_ids'] as List? ?? [],
        ),
      );
  Map<String, Object?> toJson() => {
    if (sharedName != null) 'shared_name': sharedName,
    if (releaseEventIds.isNotEmpty) 'release_event_ids': releaseEventIds,
    'opening_minor': openingMinor,
    'opened_at_ms': openedAtMs,
    'previous_close_event_id': previousCloseEventId,
  };
}

int cashNonnegative(int v) {
  if (v < 0 || v > maxAmountMinor) {
    throw const FormatException('Importe fuera de rango.');
  }
  return v;
}
