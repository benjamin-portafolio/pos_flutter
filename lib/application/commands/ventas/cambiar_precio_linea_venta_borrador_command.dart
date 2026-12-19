import '../../sync/payloads/inventory_movement_payload.dart';
import '../../sync/payloads/sale_item_snapshot.dart';

/// Intención de precio; no recibe snapshots ni alternativas desde presentación.
class CambiarPrecioLineaVentaBorradorCommand {
  CambiarPrecioLineaVentaBorradorCommand({
    required this.operationId,
    required this.saleId,
    required this.saleItemId,
    required this.expectedVersion,
    required this.expectedDraftEventId,
    required this.expectedTotalMinor,
    required this.expectedPriceSelection,
    required this.action,
    this.unitPriceMinor,
    String? reason,
  }) : reason = reason == null || reason.trim().isEmpty ? null : reason.trim() {
    for (final entry in {
      'operation_id': operationId,
      'sale_id': saleId,
      'sale_item_id': saleItemId,
      'expected_draft_event_id': expectedDraftEventId,
    }.entries) {
      if (entry.value.trim() != entry.value) {
        throw const FormatException('Identidad con espacios extremos.');
      }
      InventoryMovementPayload.requiredUuidV4(entry.value, entry.key);
    }
    if (expectedVersion < 1 ||
        expectedVersion >= SaleItemSnapshot.maxInteger ||
        expectedTotalMinor < 0 ||
        expectedTotalMinor > SaleItemSnapshot.maxInteger ||
        ![
          'inherit',
          'normal',
          'offer',
          'manual',
        ].contains(expectedPriceSelection) ||
        !['set_normal', 'set_offer', 'set_manual'].contains(action)) {
      throw const FormatException('Intención de precio inválida.');
    }
    if (action == 'set_manual') {
      if (unitPriceMinor == null ||
          unitPriceMinor! <= 0 ||
          unitPriceMinor! > SaleItemSnapshot.maxInteger ||
          (this.reason?.length ?? 0) > 200) {
        throw const FormatException('Precio manual o motivo inválido.');
      }
    } else if (unitPriceMinor != null || reason != null) {
      throw const FormatException(
        'Normal/oferta no reciben importe ni motivo.',
      );
    }
  }
  final String operationId,
      saleId,
      saleItemId,
      expectedDraftEventId,
      expectedPriceSelection,
      action;
  final int expectedVersion, expectedTotalMinor;
  final int? unitPriceMinor;
  final String? reason;

  Map<String, Object?> toJson() => {
    'operation_id': operationId,
    'sale_id': saleId,
    'sale_item_id': saleItemId,
    'expected_version': expectedVersion,
    'expected_draft_event_id': expectedDraftEventId,
    'expected_total_minor': expectedTotalMinor,
    'expected_price_selection': expectedPriceSelection,
    'action': action,
    if (action == 'set_manual') ...{
      'unit_price_minor': unitPriceMinor,
      'reason': reason,
    },
  };
  factory CambiarPrecioLineaVentaBorradorCommand.fromJson(
    Map<String, Object?> j,
  ) {
    const keys = {
      'operation_id',
      'sale_id',
      'sale_item_id',
      'expected_version',
      'expected_draft_event_id',
      'expected_total_minor',
      'expected_price_selection',
      'action',
    };
    final allowed = {
      ...keys,
      if (j['action'] == 'set_manual') ...{'unit_price_minor', 'reason'},
    };
    if (j.length != allowed.length || !allowed.every(j.containsKey)) {
      throw const FormatException('Campos de intención inválidos.');
    }
    if (j['expected_price_selection'] == null) {
      throw StateError(
        'Recaptura explícita: la partida legada no acredita alternativas.',
      );
    }
    return CambiarPrecioLineaVentaBorradorCommand(
      operationId: j['operation_id'] as String,
      saleId: j['sale_id'] as String,
      saleItemId: j['sale_item_id'] as String,
      expectedVersion: j['expected_version'] as int,
      expectedDraftEventId: j['expected_draft_event_id'] as String,
      expectedTotalMinor: j['expected_total_minor'] as int,
      expectedPriceSelection: j['expected_price_selection'] as String,
      action: j['action'] as String,
      unitPriceMinor: j['unit_price_minor'] as int?,
      reason: j['reason'] as String?,
    );
  }
}
