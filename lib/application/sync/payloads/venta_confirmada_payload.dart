import '../../../domain/ventas/card_payment.dart';
import '../../../domain/ventas/cash_rounding.dart';
import 'cash_binding_payload.dart';
import 'loyalty_sale_snapshot.dart';
import '../local_event_store.dart';
import 'confirmed_sale_line.dart';
import 'inventory_movement_payload.dart';
import 'sale_item_snapshot.dart';

class VentaConfirmadaPayload {
  VentaConfirmadaPayload({
    required this.paymentId,
    this.pricingContractVersion,
    this.pricingMode,
    this.cash,
    this.cardPayment,
    this.cashRoundingMinor,
    this.loyalty,
    this.paymentMethod = 'cash',
    String? paymentReference,
    this.clienteId,
    this.clienteEventId,
    this.clienteNombre,
    this.occurredAtMs,
    required this.totalMinor,
    required this.receivedMinor,
    required this.changeMinor,
    required this.currency,
    required List<ConfirmedSaleLine> lines,
    required List<String> dependencyEventIds,
  }) : paymentReference = normalizeReference(paymentReference),
       lines = List.unmodifiable(lines),
       dependencyEventIds = List.unmodifiable({
         ...dependencyEventIds,
         if (cash != null) cash.openingEventId,
       }) {
    if ((pricingContractVersion == null) != (pricingMode == null) ||
        (pricingContractVersion != null &&
            (![2, 3].contains(pricingContractVersion) ||
                !['normal', 'offer'].contains(pricingMode)))) {
      throw const FormatException('Contrato de precio inválido.');
    }
    for (final line in lines) {
      final s = line.snapshot;
      if (s.priceSnapshotVersion != null) {
        if (pricingContractVersion == null ||
            pricingContractVersion! < s.priceSnapshotVersion! ||
            !dependencyEventIds.contains(s.priceConfigurationEventId)) {
          throw const FormatException(
            'Falta contrato o dependencia de precio.',
          );
        }
        final offer =
            pricingMode == 'offer' && s.offerPriceMinorSnapshot != null;
        if (s.priceSelection == 'inherit' &&
            s.effectivePriceSource != (offer ? 'offer' : 'normal')) {
          throw const FormatException('Origen incoherente con tarifa global.');
        }
      }
    }
    if (loyalty != null && clienteId == null) {
      throw const FormatException('Puntos sin cliente.');
    }
    if (cashRoundingMinor != null &&
        (paymentMethod != 'cash' ||
            cashRoundingMinor != CashRounding.adjustment(totalMinor) ||
            (cashAmountMinor > 0 && cash == null))) {
      throw const FormatException('Redondeo en efectivo inválido o sin caja.');
    }
    CashBindingPayload.optional(cash?.toJson(), paymentMethod, cashAmountMinor);
    if (['cash', 'transfer', 'card'].contains(paymentMethod)) {
      InventoryMovementPayload.requiredUuidV4(paymentId ?? '', 'payment_id');
    } else if (paymentMethod != 'credit' ||
        paymentId != null ||
        clienteId == null ||
        totalMinor <= 0) {
      throw const FormatException('Crédito inválido: selecciona un cliente.');
    }
    if ((paymentMethod == 'card') != (cardPayment != null)) {
      throw const FormatException('Falta desglose del cobro con tarjeta.');
    }
    if (cardPayment != null) {
      CardPayment.fromJson(cardPayment!.toJson(), totalMinor);
      if (receivedMinor != cardPayment!.chargedMinor || changeMinor != 0) {
        throw const FormatException('Importe de tarjeta inconsistente.');
      }
    }
    if (paymentMethod == 'credit' &&
        (occurredAtMs == null ||
            occurredAtMs! <= 0 ||
            occurredAtMs! > 9007199254740991)) {
      throw const FormatException('Fecha del crédito inválida.');
    }
    if (clienteId != null) {
      InventoryMovementPayload.requiredUuidV4(clienteId!, 'cliente_id');
      InventoryMovementPayload.requiredUuidV4(
        clienteEventId ?? '',
        'cliente_event_id',
      );
      if (clienteNombre == null ||
          clienteNombre!.trim().isEmpty ||
          !dependencyEventIds.contains(clienteEventId)) {
        throw const FormatException('Falta la identidad del cliente.');
      }
    } else if (clienteEventId != null || clienteNombre != null) {
      throw const FormatException('Cliente inconsistente.');
    }
    for (final id in dependencyEventIds) {
      InventoryMovementPayload.requiredUuidV4(id, 'dependency');
    }
    final sum = lines.fold(
      BigInt.zero,
      (n, l) => n + BigInt.from(l.snapshot.totalMinor),
    );
    final movements = lines
        .expand((l) => l.consumptions)
        .map((c) => c.movementId)
        .whereType<String>()
        .toList();
    if (lines.isEmpty ||
        lines.map((l) => l.id).toSet().length != lines.length ||
        movements.toSet().length != movements.length ||
        sum != BigInt.from(totalMinor) ||
        totalMinor < 0 ||
        totalMinor > SaleItemSnapshot.maxInteger ||
        receivedMinor < 0 ||
        (paymentMethod == 'cash' && receivedMinor < cashAmountMinor) ||
        receivedMinor > SaleItemSnapshot.maxInteger ||
        (paymentMethod == 'cash' &&
            changeMinor != receivedMinor - cashAmountMinor) ||
        (paymentMethod == 'credit' &&
            (receivedMinor != 0 || changeMinor != 0)) ||
        (paymentMethod == 'transfer' &&
            (receivedMinor != totalMinor || changeMinor != 0)) ||
        currency != 'MXN' ||
        !lines.every(
          (l) => dependencyEventIds.contains(l.configurationEventId),
        )) {
      throw const FormatException('Venta, pago o total inválido.');
    }
  }
  static String? normalizeReference(String? value) {
    final normalized = value?.trim();
    if (normalized == null || normalized.isEmpty) return null;
    if (normalized.length > 500) {
      throw const FormatException('La referencia admite hasta 500 caracteres.');
    }
    return normalized;
  }

  final int? pricingContractVersion;
  final String? pricingMode;
  final CashBindingPayload? cash;
  final CardPayment? cardPayment;

  /// NULL = sin redondeo; cero = configuración activa y total ya entero.
  final int? cashRoundingMinor;
  int get cashAmountMinor => totalMinor + (cashRoundingMinor ?? 0);
  final LoyaltySaleSnapshot? loyalty;
  final String? paymentReference;
  static const aggregateType = 'sale';
  static const eventType = 'venta_confirmada';
  final String? paymentId, clienteId, clienteEventId, clienteNombre;
  final String currency, paymentMethod;
  bool get isCredit => paymentMethod == 'credit';
  final int totalMinor, receivedMinor, changeMinor;
  final int? occurredAtMs;
  final List<ConfirmedSaleLine> lines;
  final List<String> dependencyEventIds;
  Map<String, Object?> toJson() => {
    if (cash != null) 'cash': cash!.toJson(),
    if (cashRoundingMinor != null) 'cash_rounding_minor': cashRoundingMinor,
    if (cardPayment != null) 'card_payment': cardPayment!.toJson(),
    if (loyalty != null) 'loyalty': loyalty!.toJson(),
    if (pricingContractVersion != null) ...{
      'pricing_contract_version': pricingContractVersion,
      'pricing_mode': pricingMode,
    },
    'payment_id': paymentId,
    'payment_method': paymentMethod,
    if (paymentReference != null) 'payment_reference': paymentReference,
    if (occurredAtMs != null) 'occurred_at_ms': occurredAtMs,
    if (clienteId != null) ...{
      'cliente_id': clienteId,
      'cliente_event_id': clienteEventId,
      'cliente_nombre': clienteNombre,
    },
    'total_minor': totalMinor,
    'received_minor': receivedMinor,
    'change_minor': changeMinor,
    'currency': currency,
    'lines': lines.map((l) => l.toJson()).toList(),
    'dependency_event_ids': dependencyEventIds,
  };
  factory VentaConfirmadaPayload.fromJson(Map<String, Object?> j) {
    if ((j.containsKey('pricing_contract_version') ||
            j.containsKey('pricing_mode')) &&
        (![2, 3].contains(j['pricing_contract_version']) ||
            !['normal', 'offer'].contains(j['pricing_mode']))) {
      throw const FormatException('Contrato de precio incompleto.');
    }
    return VentaConfirmadaPayload(
      cashRoundingMinor: j['cash_rounding_minor'] as int?,
      cash: CashBindingPayload.optional(
        j['cash'],
        j['payment_method'] as String,
        (j['total_minor'] as int) + ((j['cash_rounding_minor'] as int?) ?? 0),
      ),
      loyalty: j['loyalty'] == null
          ? null
          : LoyaltySaleSnapshot.fromJson(
              Map<String, Object?>.from(j['loyalty'] as Map),
            ),
      cardPayment: j['card_payment'] == null
          ? null
          : CardPayment.fromJson(
              Map<String, Object?>.from(j['card_payment'] as Map),
              j['total_minor'] as int,
            ),
      paymentId: j['payment_id'] as String?,
      pricingContractVersion: j['pricing_contract_version'] as int?,
      pricingMode: j['pricing_mode'] as String?,
      paymentMethod: j['payment_method'] as String,
      paymentReference: j['payment_reference'] as String?,
      occurredAtMs: j['occurred_at_ms'] as int?,
      clienteId: j['cliente_id'] as String?,
      clienteEventId: j['cliente_event_id'] as String?,
      clienteNombre: j['cliente_nombre'] as String?,
      totalMinor: j['total_minor'] as int,
      receivedMinor: j['received_minor'] as int,
      changeMinor: j['change_minor'] as int,
      currency: j['currency'] as String,
      lines: (j['lines'] as List)
          .map(
            (l) =>
                ConfirmedSaleLine.fromJson(Map<String, Object?>.from(l as Map)),
          )
          .toList(),
      dependencyEventIds: (j['dependency_event_ids'] as List).cast<String>(),
    );
  }
  List<LocalEventRef> refs(String saleId) => [
    ...?cash?.refs,
    if (loyalty != null)
      LocalEventRef.affects(refType: 'loyalty_account', refId: clienteId!),
    LocalEventRef.affects(refType: 'sale', refId: saleId),
    if (paymentId != null)
      LocalEventRef.affects(refType: 'payment', refId: paymentId!),
    if (isCredit) LocalEventRef.affects(refType: 'credit', refId: saleId),
    if (clienteId != null)
      LocalEventRef.uses(refType: 'cliente', refId: clienteId!),
    if (isCredit)
      LocalEventRef.affects(refType: 'customer_account', refId: clienteId!),
    for (final l in lines) ...[
      LocalEventRef.affects(refType: 'sale_item', refId: l.id),
      LocalEventRef.uses(refType: 'product', refId: l.productId),
      LocalEventRef.uses(
        refType: 'product_variant',
        refId: l.snapshot.variantId,
      ),
      LocalEventRef.uses(refType: 'recipe', refId: l.snapshot.variantId),
      if (l.saleUnitId != null)
        LocalEventRef.uses(refType: 'unit', refId: l.saleUnitId!),
      for (final c in l.consumptions) ...[
        LocalEventRef.uses(refType: 'inventory_item', refId: c.inventoryItemId),
        if (c.movementId != null)
          LocalEventRef.affects(
            refType: 'inventory_movement',
            refId: c.movementId!,
          ),
      ],
    ],
  ];
}
