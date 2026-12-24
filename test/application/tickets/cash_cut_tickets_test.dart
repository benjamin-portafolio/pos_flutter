import 'package:pos_flutter/application/printing/printer_profile.dart';
import 'package:pos_flutter/data/printing/thermal_ticket_renderer.dart';
import '../../support/thermal_ticket_fixtures.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/tickets/cash_cut_tickets.dart';
import 'package:pos_flutter/domain/ventas/sale_adjustment_document.dart';
import 'package:pos_flutter/domain/ventas/adjusted_sale.dart';
import 'package:pos_flutter/domain/ventas/sale_adjustment_status.dart';
import '../../support/cash_cut_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final paper in PrinterPaper.values) {
    test('ambos formatos generan bandas completas en $paper', () async {
      final tickets = CashCutTickets(
        cutReport([
          cutSale('s', [cutItem()]),
        ]),
      );
      final profile = thermalProfile(paper: paper);
      for (final document in [tickets.summary, tickets.products]) {
        final bands = await const ThermalTicketRenderer()
            .render(document, profile)
            .toList();
        expect(bands, isNotEmpty);
        expect(
          bands.every((b) => b.width == profile.printableWidthDots),
          isTrue,
        );
        expect(bands.fold(0, (n, b) => n + b.height), greaterThan(100));
      }
    });
  }

  test(
    '14 ventas acumulan cantidades e importes reales con precios distintos',
    () {
      final sales = [
        for (var i = 0; i < 14; i++)
          cutSale('s$i', [cutItem(amount: i == 0 ? 2000 : 2500)]),
      ];
      final ticket = CashCutTickets(cutReport(sales)).products;
      expect(ticket.itemRows, hasLength(1));
      expect(ticket.itemRows.single[2], '14 pzas');
      expect(ticket.itemRows.single[3], r'$345.00');
      expect(ticket.totals.last, ('Ventas netas', r'$345.00'));
    },
  );
  test(
    'separa variantes y piezas de kg, suma pesos sin redondear el dinero',
    () {
      final ticket = CashCutTickets(
        cutReport([
          cutSale('s', [
            cutItem(),
            cutItem(id: '2', variant: 'v2'),
            cutItem(id: '3', pieces: null, measured: 750),
            cutItem(id: '4', pieces: null, measured: 250),
          ]),
        ]),
      ).products;
      expect(ticket.itemRows, hasLength(3));
      expect(ticket.itemRows.map((r) => r[2]), containsAll(['1 pzas', '1 kg']));
      expect(ticket.totals.last.$2, r'$100.00');
    },
  );
  test('anulación elimina cantidad neta y desglosa devolución', () {
    final original = cutSale('s', [cutItem()]);
    final adjustment = SaleAdjustmentDocument(
      operationId: 'a',
      eventId: 'e',
      saleId: 's',
      businessDate: '2026-12-24',
      reason: 'Cancelada',
      userId: 'u',
      deviceId: 'd',
      occurredAt: DateTime(2026, 12, 24, 12),
      amountMinor: 2500,
      method: 'cash',
      settlementAction: 'cash_refund',
      deliveryStatus: 'not_required',
      officialStatus: SaleAdjustmentStatus.voided,
      localStatus: SaleAdjustmentStatus.voided,
      officialRevision: 1,
      localRevision: 1,
      physicalEffectIds: [],
      lines: [
        (
          saleItemId: 'line',
          quantityAtomic: 1,
          amountMinor: 2500,
          recoveredCostMinor: null,
          destination: 'restock',
        ),
      ],
    );
    final sale = original.withAdjustments(
      AdjustedSale(
        original: original,
        status: SaleAdjustmentStatus.voided,
        adjustments: [adjustment],
      ),
    );
    final ticket = CashCutTickets(cutReport([sale])).products;
    expect(ticket.itemRows.single[1], 'Devuelto / anulado');
    expect(ticket.totals.last.$2, r'$0.00');
  });
  test(
    'resumen conserva efectivo congelado y separa ventas de transferencias',
    () {
      final report = cutReport([
        cutSale('t', [cutItem()], method: 'transfer'),
      ]);
      final summary = CashCutTickets(report).summary;
      expect(summary.itemRows, isEmpty);
      expect(summary.totals, contains(('Ventas por transferencia', r'$25.00')));
      expect(summary.totals, contains(('Efectivo esperado', r'$500.00')));
      expect(CashCutTickets.money(BigInt.from(-1)), r'-$0.01');
    },
  );
}
