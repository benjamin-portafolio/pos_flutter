import '../../domain/caja/cash_movement.dart';
import '../../domain/caja/cash_cut_report.dart';
import '../../domain/ventas/sale_draft_item.dart';
import 'ticket_document.dart';

/// Ambos documentos comparten la misma lectura; no consultan el catálogo actual.
class CashCutTickets {
  CashCutTickets(this.report, {this.businessName, this.deviceLabel});
  final String Function(String)? deviceLabel;
  String _device(String id) => deviceLabel?.call(id) ?? id;
  final CashCutReport report;
  final String? businessName;
  static String money(BigInt n) =>
      '${n.isNegative ? '-' : ''}\$${n.abs() ~/ BigInt.from(100)}.${(n.abs() % BigInt.from(100)).toString().padLeft(2, '0')}';
  static String date(int ms) => DateTime.fromMillisecondsSinceEpoch(
    ms,
  ).toLocal().toString().substring(0, 16);
  List<String> get _details => [
    'Terminal: ${_device(report.session.deviceId)}',
    'Apertura: ${date(report.session.openedAtMs)}',
    'Responsable: ${report.session.closedByUserId ?? report.session.openedByUserId}',
    if (report.session.shared != null)
      'Cajón compartido: ${report.session.shared!.name}',
    if (report.session.shared?.exceptionReason != null) ...[
      'Finalizada con excepción: ${report.session.shared!.exceptionReason}',
      'Sin confirmar: ${report.session.shared!.missingDevices.map(_device).join(', ')}',
    ],
    if ([
      'pending',
      'rejected',
      'conflict',
    ].contains(report.session.deliveryStatus))
      'Estado del corte: ${switch (report.session.deliveryStatus) {
        'pending' => 'Pendiente de aceptación',
        'rejected' => 'Rechazado',
        _ => 'Requiere atención',
      }}',
  ];
  Map<String, BigInt> get _gross {
    final result = <String, BigInt>{};
    for (final sale in report.sales) {
      result.update(
        sale.paymentMethod,
        (n) => n + BigInt.from(sale.totalMinor),
        ifAbsent: () => BigInt.from(sale.totalMinor),
      );
    }
    return result;
  }

  BigInt get _returns => report.sales
      .expand((s) => s.adjustments)
      .fold(BigInt.zero, (n, a) => n + BigInt.from(a.amountMinor));
  BigInt get _sold => _gross.values.fold(BigInt.zero, (n, v) => n + v);
  List<(String, String)> get _salesTotals => [
    for (final entry in _gross.entries)
      (
        'Ventas ${switch (entry.key) {
          'cash' => 'en efectivo',
          'transfer' => 'por transferencia',
          'card' => 'con tarjeta',
          'credit' => 'a crédito',
          _ => entry.key,
        }}',
        money(entry.value),
      ),
    ('Ventas brutas', money(_sold)),
    ('Devoluciones / anulaciones', money(_returns)),
    ('Ventas netas', money(_sold - _returns)),
  ];
  TicketDocument _document(
    String title, {
    required List<List<String>> rows,
    required List<(String, String)> totals,
    List<String> details = const [],
  }) => TicketDocument(
    title: title,
    businessName: businessName,
    identifier: 'Corte: ${report.session.id}',
    date: date(report.session.closedAtMs!),
    dateLabel: 'Cierre',
    currency: 'MXN',
    details: [..._details, ...details],
    itemRows: rows,
    showItemHeader: rows.isNotEmpty,
    totals: totals,
    itemColumnLabels: const ['Producto', 'Detalle', 'Cantidad', 'Importe'],
    footer:
        'Resumen del corte. Las transferencias y el crédito no aumentan el efectivo del cajón.',
  );
  TicketDocument get summary {
    final s = report.session;
    final movements = [...s.closedMovements!]
      ..sort((a, b) => (a.localSequence ?? 0).compareTo(b.localSequence ?? 0));
    String label(String type) => switch (type) {
      'sale_payment' => 'Cobro de venta',
      'customer_payment' => 'Abono de cliente',
      'sale_adjustment' => 'Devolución / anulación',
      'sale_reconciliation' => 'Conciliación',
      _ => 'Registro adicional',
    };
    final expenses = movements
        .where((m) => m.sourceType == 'financial_entry' && m.direction == 'out')
        .toList();
    final other = movements
        .where((m) => m.sourceType != 'sale_payment' && !expenses.contains(m))
        .toList();
    String movementText(CashMovement m) =>
        '${m.createdAt == null ? 'Sin fecha' : date(m.createdAt!.millisecondsSinceEpoch)} · ${m.direction == 'in' ? 'Entrada' : 'Salida'} · ${report.movementDescriptions[m.sourceId] ?? label(m.sourceType)}: ${money(BigInt.from(m.amountMinor))}';
    return _document(
      'CORTE DE CAJA',
      rows: [],
      details: [
        'GASTOS Y SALIDAS ADICIONALES EN EFECTIVO',
        if (expenses.isEmpty) 'Sin gastos registrados en el cajón.',
        for (final m in expenses) movementText(m),
        if (other.isNotEmpty) ...[
          'OTROS MOVIMIENTOS DE EFECTIVO',
          for (final m in other) movementText(m),
        ],
        if (report.transferExpenses.isNotEmpty) ...[
          'GASTOS POR TRANSFERENCIA (fuera del cajón)',
          for (final expense in report.transferExpenses)
            '${expense.description}: ${money(BigInt.from(expense.amountMinor))}',
        ],
        if (s.notes != null) 'Observaciones: ${s.notes}',
      ],
      totals: [
        ..._salesTotals,
        (
          'Gastos / salidas adicionales en efectivo',
          money(
            expenses.fold(
              BigInt.zero,
              (n, m) => n + BigInt.from(m.amountMinor),
            ),
          ),
        ),
        if (report.sales.any((sale) => sale.cashRoundingMinor != null))
          (
            'Ajuste por redondeo de efectivo',
            money(
              report.sales.fold(
                BigInt.zero,
                (n, sale) => n + BigInt.from(sale.cashRoundingMinor ?? 0),
              ),
            ),
          ),
        ('Fondo inicial', money(BigInt.from(s.openingMinor))),
        ('+ Entradas de efectivo', money(s.incomeMinor)),
        ('- Salidas de efectivo', money(s.expenseMinor)),
        ('Efectivo esperado', money(s.expectedMinor)),
        ('Efectivo contado', money(BigInt.from(s.countedMinor!))),
        (
          s.differenceMinor!.isNegative
              ? 'Faltante'
              : s.differenceMinor == BigInt.zero
              ? 'Diferencia'
              : 'Sobrante',
          money(s.differenceMinor!.abs()),
        ),
      ],
    );
  }

  TicketDocument get products {
    final groups = <(String, String?, String?, int?, bool), _ProductTotal>{};
    final returned = <(String, String?, String?, int?, bool), _ProductTotal>{};
    void add(
      Map<(String, String?, String?, int?, bool), _ProductTotal> target,
      SaleDraftItem item,
      int quantity,
      int amount,
    ) {
      final key = (
        item.variantId,
        item.unitCode,
        item.unitSymbol,
        item.unitAtomicFactor,
        item.quantity != null,
      );
      final group = target.putIfAbsent(key, () => _ProductTotal(item));
      group.quantity += BigInt.from(quantity);
      group.amount += BigInt.from(amount);
    }

    for (final sale in report.sales) {
      for (final item in sale.items) {
        add(
          groups,
          item,
          item.quantity ?? item.measuredQuantityAtomic!,
          item.totalMinor,
        );
      }
      for (final adjustment in sale.adjustments) {
        for (final line in adjustment.lines) {
          final item = sale.items.singleWhere((i) => i.id == line.saleItemId);
          add(returned, item, line.quantityAtomic, line.amountMinor);
          add(groups, item, -line.quantityAtomic, -line.amountMinor);
        }
      }
    }
    List<List<String>> rows(
      Map<(String, String?, String?, int?, bool), _ProductTotal> source, {
      bool returns = false,
    }) {
      final values =
          source.values
              .where(
                (v) => v.quantity != BigInt.zero || v.amount != BigInt.zero,
              )
              .toList()
            ..sort((a, b) => a.name.compareTo(b.name));
      return [
        for (final v in values)
          [
            v.name,
            returns ? 'Devuelto / anulado' : 'Acumulado neto',
            v.formattedQuantity,
            money(v.amount),
          ],
      ];
    }

    return _document(
      'VENTAS POR PRODUCTO',
      rows: [...rows(groups), ...rows(returned, returns: true)],
      details: [
        'Cantidades netas del turno. Devoluciones desglosadas por separado.',
        if (report.sales.isEmpty) 'Sin ventas incluidas en este corte.',
      ],
      totals: _salesTotals,
    );
  }
}

class _ProductTotal {
  _ProductTotal(this.item);
  final SaleDraftItem item;
  BigInt quantity = BigInt.zero, amount = BigInt.zero;
  String get name => [
    item.productName,
    if (item.variantName?.isNotEmpty ?? false) item.variantName!,
  ].join(' · ');
  String get formattedQuantity {
    if (item.quantity != null) return '$quantity pzas';
    final factor = BigInt.from(item.unitAtomicFactor!);
    final whole = quantity ~/ factor;
    var remainder = quantity.remainder(factor).abs();
    var decimals = '';
    while (remainder != BigInt.zero && decimals.length < 12) {
      remainder *= BigInt.from(10);
      decimals += '${remainder ~/ factor}';
      remainder %= factor;
    }
    return '$whole${decimals.isEmpty ? '' : '.$decimals'} ${item.unitSymbol}';
  }
}
