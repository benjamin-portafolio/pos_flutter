import 'card_payment.dart';
import 'sale_draft_item.dart';
import 'adjusted_sale.dart';
import 'sale_adjustment_document.dart';
import 'sale_adjustment_status.dart';

/// Recibo de negocio conservado aun cuando la entrega requiera atención.
class ConfirmedSale {
  ConfirmedSale({
    this.pricingContractVersion,
    this.pricingMode,
    required this.id,
    this.paymentMethod = 'cash',
    this.paymentReference,
    this.cardPayment,
    this.cashRoundingMinor,
    this.clienteId,
    this.clienteNombre,
    required this.createdAt,
    required this.totalMinor,
    required this.receivedMinor,
    required this.changeMinor,
    required this.currency,
    required this.deliveryStatus,
    required this.reason,
    this.adjustments = const [],
    this.adjustmentStatus = SaleAdjustmentStatus.current,
    required List<SaleDraftItem> items,
  }) : items = List.unmodifiable(items);
  final CardPayment? cardPayment;
  final int? cashRoundingMinor;
  int get cashAmountMinor => totalMinor + (cashRoundingMinor ?? 0);
  final int? pricingContractVersion;
  final String? pricingMode;
  String get effectivePricingMode => pricingMode ?? 'unknown';
  final String id, currency, deliveryStatus, paymentMethod;
  final String? clienteId, clienteNombre, paymentReference;
  bool get isCredit => paymentMethod == 'credit';
  final DateTime createdAt;
  final int totalMinor, receivedMinor, changeMinor;
  final String? reason;
  final List<SaleDraftItem> items;
  final List<SaleAdjustmentDocument> adjustments;
  final SaleAdjustmentStatus adjustmentStatus;
  AdjustedSale get adjusted => AdjustedSale(
    original: this,
    status: adjustmentStatus,
    adjustments: adjustments,
  );
  ConfirmedSale withAdjustments(AdjustedSale sale) => ConfirmedSale(
    id: id,
    pricingContractVersion: pricingContractVersion,
    pricingMode: pricingMode,
    paymentMethod: paymentMethod,
    paymentReference: paymentReference,
    cardPayment: cardPayment,
    cashRoundingMinor: cashRoundingMinor,
    clienteId: clienteId,
    clienteNombre: clienteNombre,
    createdAt: createdAt,
    totalMinor: totalMinor,
    receivedMinor: receivedMinor,
    changeMinor: changeMinor,
    currency: currency,
    deliveryStatus: deliveryStatus,
    reason: reason,
    items: items,
    adjustments: sale.adjustments,
    adjustmentStatus: sale.status,
  );
}
