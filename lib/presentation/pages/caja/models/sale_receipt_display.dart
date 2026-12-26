import '../../../../domain/ventas/confirmed_sale.dart';
import 'sale_draft_display.dart';
import '../../../../application/tickets/ticket_document.dart';

/// Cobro conservado con el nombre comercial vigente al preparar el recibo.
class SaleReceiptDisplay {
  const SaleReceiptDisplay(this.sale, {this.businessName});

  static const _footer = 'Si no recibes tu ticket, tu compra es gratis.';

  final ConfirmedSale sale;
  final String? businessName;
  String get paymentLabel => switch (sale.paymentMethod) {
    'cash' => 'Efectivo',
    'transfer' => 'Transferencia',
    'card' => 'Tarjeta',
    'credit' => 'Crédito',
    _ => throw StateError('Método desconocido: ${sale.paymentMethod}'),
  };

  int get distinctItems =>
      sale.items.map((item) => item.variantId).toSet().length;

  String get quantities => SaleDraftDisplay.receiptQuantities(sale.items);

  String get date {
    final local = sale.createdAt.toLocal();
    String pad(int value) => value.toString().padLeft(2, '0');
    return '${pad(local.day)}/${pad(local.month)}/${local.year} '
        '${pad(local.hour)}:${pad(local.minute)}';
  }

  List<List<String>> get itemRows => [
    for (final item in sale.items)
      [
        [
          item.productName,
          if (item.variantName?.isNotEmpty ?? false) item.variantName!,
        ].join('\n'),
        SaleDraftDisplay.price(item),
        SaleDraftDisplay.quantity(item),
        SaleDraftDisplay.money(item.totalMinor),
      ],
  ];

  List<(String, String)> get totals => [
    ('Subtotal', SaleDraftDisplay.money(sale.totalMinor)),
    if (sale.cashRoundingMinor != null)
      (
        'Ajuste por redondeo',
        '${sale.cashRoundingMinor! < 0 ? '-' : '+'}${SaleDraftDisplay.money(sale.cashRoundingMinor!.abs())}',
      ),
    if (sale.cardPayment != null)
      (
        'Extra por pago con tarjeta',
        SaleDraftDisplay.money(
          sale.cardPayment!.chargedMinor - sale.totalMinor,
        ),
      ),
    (
      'Total general',
      SaleDraftDisplay.money(
        sale.cardPayment?.chargedMinor ?? sale.cashAmountMinor,
      ),
    ),
    if (sale.cardPayment != null)
      (
        'Tarjeta recibida',
        SaleDraftDisplay.money(sale.cardPayment!.chargedMinor),
      ),
    if (sale.paymentMethod == 'transfer')
      ('Transferencia recibida', SaleDraftDisplay.money(sale.totalMinor)),
    if (sale.isCredit)
      ('Cargo a la cuenta', SaleDraftDisplay.money(sale.totalMinor)),
    if (sale.paymentMethod == 'cash')
      ('Efectivo recibido', SaleDraftDisplay.money(sale.receivedMinor)),
    if (sale.paymentMethod == 'cash')
      ('Cambio', SaleDraftDisplay.money(sale.changeMinor)),
  ];

  TicketDocument get ticket => TicketDocument(
    businessName: businessName,
    title: 'RECIBO DE VENTA',
    identifier: 'Recibo # ${sale.id}',
    date: date,
    currency: sale.currency,
    details: [
      if (sale.paymentReference != null) 'Referencia: ${sale.paymentReference}',
      if (sale.clienteNombre != null) 'Cliente: ${sale.clienteNombre}',
    ],
    summary: [
      paymentLabel,
      '$distinctItems',
      quantities,
      SaleDraftDisplay.money(
        sale.cardPayment?.chargedMinor ?? sale.cashAmountMinor,
      ),
    ],
    itemRows: itemRows,
    totals: totals,
    footer: _footer,
  );

  String get semanticLabel => [
    ?businessName,
    'Recibo ${sale.id}',
    'Fecha: $date',
    if (sale.paymentReference != null) 'Referencia: ${sale.paymentReference}',
    if (sale.clienteNombre != null) 'Cliente: ${sale.clienteNombre}',
    '$paymentLabel. $distinctItems productos diferentes. $quantities.',
    'Monto: ${SaleDraftDisplay.money(sale.cardPayment?.chargedMinor ?? sale.cashAmountMinor)} ${sale.currency}',
    for (final row in itemRows)
      '${row[0]}, precio ${row[1]}, cantidad ${row[2]}, importe ${row[3]}',
    for (final total in totals) '${total.$1}: ${total.$2}',
    _footer,
  ].join('\n');
}
