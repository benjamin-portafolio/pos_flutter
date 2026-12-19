import '../local_pricing_event_identity.dart';
import '../models/sync_event.dart';
import 'inventory_movement_payload.dart';
import 'manual_price_metadata.dart';
import 'sale_item_snapshot.dart';

/// Contrato v1 del ajuste local. Solo representa transiciones aplicadas.
class PrecioLineaVentaBorradorCambiadoPayload {
  PrecioLineaVentaBorradorCambiadoPayload({
    required this.action,
    required this.saleItemId,
    required this.expectedDraftEventId,
    required this.expectedPriceSelection,
    required this.previousPricingContractVersion,
    required this.pricingMode,
    required this.before,
    required this.after,
    required this.previousTotalMinor,
    required this.totalMinor,
  }) {
    if (saleItemId.trim() != saleItemId ||
        expectedDraftEventId.trim() != expectedDraftEventId) {
      throw const FormatException('Identidad de precio con espacios.');
    }
    InventoryMovementPayload.requiredUuidV4(saleItemId, 'sale_item_id');
    InventoryMovementPayload.requiredUuidV4(
      expectedDraftEventId,
      'expected_draft_event_id',
    );
    if (![2, 3].contains(previousPricingContractVersion) ||
        (before.priceSnapshotVersion == 3 &&
            previousPricingContractVersion != 3) ||
        expectedPriceSelection != before.priceSelection ||
        !LocalPricingEventIdentity.jsonEqual(
          before.toCapturedJson(),
          before.withPricingMode(pricingMode).toCapturedJson(),
        ) ||
        previousTotalMinor < 0 ||
        previousTotalMinor > SaleItemSnapshot.maxInteger ||
        totalMinor < 0 ||
        totalMinor > SaleItemSnapshot.maxInteger) {
      throw const FormatException('Base de precio incoherente.');
    }
    final resolved = resolveAfter(
      before: before,
      action: action,
      unitPriceMinor: action == 'set_manual' ? after.unitPriceMinor : null,
      metadata: after.manualPriceMetadata,
    );
    if (resolved == null ||
        !LocalPricingEventIdentity.jsonEqual(
          resolved.toJson(),
          after.toJson(),
        ) ||
        BigInt.from(previousTotalMinor) -
                BigInt.from(before.totalMinor) +
                BigInt.from(after.totalMinor) !=
            BigInt.from(totalMinor)) {
      throw const FormatException(
        'Transición de precio inválida o sin efecto.',
      );
    }
  }
  static const aggregateType = 'sale_draft';
  static const eventType = 'precio_linea_venta_borrador_cambiado';
  final String action,
      saleItemId,
      expectedDraftEventId,
      expectedPriceSelection,
      pricingMode;
  final int previousPricingContractVersion, previousTotalMinor, totalMinor;
  final SaleItemSnapshot before, after;

  /// Null significa no-op y conserva el snapshot/evidencia original.
  static SaleItemSnapshot? resolveAfter({
    required SaleItemSnapshot before,
    required String action,
    int? unitPriceMinor,
    ManualPriceMetadata? metadata,
  }) {
    if (![2, 3].contains(before.priceSnapshotVersion)) {
      throw StateError('Recaptura la línea legada para cambiar su precio.');
    }
    if (!['set_normal', 'set_offer', 'set_manual'].contains(action)) {
      throw const FormatException('Acción de precio inválida.');
    }
    final selection = action.substring(4);
    if (selection == 'offer' && before.offerPriceMinorSnapshot == null) {
      throw StateError('Sin oferta configurada.');
    }
    if (selection == 'manual') {
      if (unitPriceMinor == null ||
          unitPriceMinor <= 0 ||
          unitPriceMinor > SaleItemSnapshot.maxInteger ||
          metadata == null) {
        throw const FormatException('Falta precio o evidencia manual.');
      }
    } else {
      if (unitPriceMinor != null || metadata != null) {
        throw const FormatException(
          'Normal/oferta no reciben precio libre ni evidencia.',
        );
      }
    }
    if (isNoOp(
      before: before,
      action: action,
      unitPriceMinor: unitPriceMinor,
    )) {
      return null;
    }
    return SaleItemSnapshot.fromJson({
      ...before.toCapturedJson(),
      'price_snapshot_version': 3,
      'price_selection': selection,
      'effective_price_source': selection,
      'unit_price_minor': selection == 'manual'
          ? unitPriceMinor
          : selection == 'offer'
          ? before.offerPriceMinorSnapshot
          : before.normalPriceMinorSnapshot,
      'manual_price_metadata': selection == 'manual'
          ? metadata!.toJson()
          : null,
    });
  }

  /// Misma decisión usada por el motor y la habilitación del formulario.
  /// La validez monetaria y la disponibilidad se comprueban por separado.
  static bool isNoOp({
    required SaleItemSnapshot before,
    required String action,
    int? unitPriceMinor,
  }) => action == 'set_manual'
      ? unitPriceMinor == before.unitPriceMinor
      : before.priceSelection == action.substring(4) ||
            (before.priceSelection == 'inherit' &&
                before.effectivePriceSource == action.substring(4));

  void validateEvent(SyncEvent event) {
    InventoryMovementPayload.requiredUuidV4(event.eventId, 'event_id');
    InventoryMovementPayload.requiredUuidV4(event.aggregateId, 'sale_id');
    // Valida contexto y precisión incluso para selecciones normal/oferta.
    final evidence = ManualPriceMetadata(
      operationId: event.eventId,
      userId: event.userId,
      deviceId: event.deviceId,
      changedAtMs: event.createdAtLocal.millisecondsSinceEpoch,
      reason: after.manualPriceMetadata?.reason,
    );
    if (event.aggregateId.trim() != event.aggregateId ||
        event.aggregateType != aggregateType ||
        event.eventType != eventType ||
        event.deliveryStatus != 'not_required' ||
        event.serverSequence != null ||
        event.baseServerSequence != null ||
        event.createdAtServer != null ||
        event.baseVersion == null ||
        event.baseVersion! < 1 ||
        event.baseVersion! >= SaleItemSnapshot.maxInteger ||
        event.createdAtLocal.microsecondsSinceEpoch % 1000 != 0 ||
        (action == 'set_manual' && evidence != after.manualPriceMetadata)) {
      throw const FormatException(
        'Sobre de precio exclusivamente local inválido.',
      );
    }
  }

  Map<String, Object?> toJson() => {
    'payload_version': 1,
    'action': action,
    'sale_item_id': saleItemId,
    'expected_draft_event_id': expectedDraftEventId,
    'expected_price_selection': expectedPriceSelection,
    'previous_pricing_contract_version': previousPricingContractVersion,
    'pricing_contract_version': 3,
    'pricing_mode': pricingMode,
    'before': before.toCapturedJson(),
    'after': after.toJson(),
    'previous_total_minor': previousTotalMinor,
    'total_minor': totalMinor,
  };
  factory PrecioLineaVentaBorradorCambiadoPayload.fromJson(
    Map<String, Object?> j,
  ) {
    const keys = {
      'payload_version',
      'action',
      'sale_item_id',
      'expected_draft_event_id',
      'expected_price_selection',
      'previous_pricing_contract_version',
      'pricing_contract_version',
      'pricing_mode',
      'before',
      'after',
      'previous_total_minor',
      'total_minor',
    };
    if (j.length != keys.length ||
        !keys.every(j.containsKey) ||
        j['payload_version'] != 1 ||
        j['pricing_contract_version'] != 3) {
      throw const FormatException(
        'Payload de precio desconocido o incompleto.',
      );
    }
    return PrecioLineaVentaBorradorCambiadoPayload(
      action: j['action'] as String,
      saleItemId: j['sale_item_id'] as String,
      expectedDraftEventId: j['expected_draft_event_id'] as String,
      expectedPriceSelection: j['expected_price_selection'] as String,
      previousPricingContractVersion:
          j['previous_pricing_contract_version'] as int,
      pricingMode: j['pricing_mode'] as String,
      before: SaleItemSnapshot.fromJson(
        Map<String, Object?>.from(j['before'] as Map),
      ),
      after: SaleItemSnapshot.fromJson(
        Map<String, Object?>.from(j['after'] as Map),
      ),
      previousTotalMinor: j['previous_total_minor'] as int,
      totalMinor: j['total_minor'] as int,
    );
  }
}
