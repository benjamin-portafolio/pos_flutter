class ConfirmarVentaCommand {
  const ConfirmarVentaCommand({
    required this.saleId,
    required this.expectedDraftEventId,
    required this.expectedTotalMinor,
    this.expectedVersion,
    this.receivedMinor,
    this.expectedCashRoundingMinor,
    this.clienteId,
    this.paymentMethod = 'cash',
    this.paymentReference,
    this.cardCommissionBps,
    this.cardChargeCustomer = false,
  });
  final String saleId, expectedDraftEventId, paymentMethod;
  final String? clienteId, paymentReference;
  final int expectedTotalMinor;
  final int? cardCommissionBps;
  final bool cardChargeCustomer;
  final int? expectedVersion;

  /// null equivale al importe exacto; nunca incluye cambio en el pago aplicado.
  final int? receivedMinor;

  /// Cotización revisada en pantalla; null exige no aplicar redondeo.
  final int? expectedCashRoundingMinor;
}
