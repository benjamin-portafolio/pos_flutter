import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/sync/models/sync_event.dart';
import 'package:pos_flutter/application/sync/payloads/sale_adjustment_rules.dart';
import 'package:pos_flutter/application/sync/payloads/sale_item_snapshot.dart';
import 'package:pos_flutter/application/sync/payloads/venta_confirmada_payload.dart';
import 'package:pos_flutter/data/repositories/confirmed_sale_repository_impl.dart';
import 'package:pos_flutter/domain/repositories/confirmed_sale_repository.dart';
import 'package:pos_flutter/domain/ventas/confirmed_sale.dart';
import 'package:pos_flutter/presentation/pages/articulos/measured_sale_preview.dart';
import 'package:pos_flutter/presentation/pages/caja/models/sale_draft_snapshot.dart';
import 'package:pos_flutter/presentation/pages/caja/models/sale_receipt_display.dart';
import 'package:pos_flutter/presentation/pages/caja/sale_receipt_screen.dart';
import 'package:pos_flutter/presentation/pages/hoy/today_sales_screen.dart';
import 'package:pos_flutter/presentation/pages/informes/models/category_sales_report.dart';
import 'package:pos_flutter/presentation/pages/informes/models/report_period.dart';
import 'package:pos_flutter/presentation/pages/informes/models/sales_reports_calculator.dart';
import 'package:pos_flutter/presentation/tickets/ticket_print_action.dart';
import '../../../support/line_pricing_harness.dart';
import '../../../support/pump_receipt_image.dart';

SyncEvent _event(String id) => SyncEvent(
  eventId: pricingId(100),
  aggregateType: 'sale',
  aggregateId: pricingId(2),
  eventType: VentaConfirmadaPayload.eventType,
  deviceId: 'device-local',
  userId: 'owner-local',
  createdAtLocal: DateTime.utc(2026, 12, 18, 12),
  deliveryStatus: 'not_required',
  payload: object(linePricingCase(id)['input']),
);

class _Sales implements ConfirmedSaleRepository {
  _Sales(this.sale);
  final ConfirmedSale sale;
  @override
  Stream<List<ConfirmedSale>> watchSales() => Stream.value([sale]);
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final mode in AppMode.values) {
    for (final id in [
      'V2-normal',
      'V3-normal',
      'V3-offer',
      'V3-manual',
      'V3-measured',
    ]) {
      for (final present in [false, true]) {
        test(
          '${mode.name} $id helper $present adaptadores conservan selección/evidencia/presencia',
          () async {
            final json = object(linePricingCase(id)['input']);
            if (present) {
              json['consumption_configuration_key'] = null;
            } else {
              json.remove('consumption_configuration_key');
            }
            final s = SaleItemSnapshot.fromJson(json);
            final h = LinePricingHarness(mode);
            try {
              await h.catalog();
              await h.seed(snapshot: s);
              final draft = (await h.repository.watchCurrentDraft().first)!;
              expect(
                SaleDraftSnapshot.fromItem(draft.items.single).toCapturedJson(),
                s.toCapturedJson(),
              );
              // Las excepciones no acumulan en una captura nueva heredada, aun con igual importe.
              final fresh = s.priceSelection == 'inherit'
                  ? s
                  : SaleItemSnapshot.fromJson({
                      ...s.toCapturedJson(),
                      'price_snapshot_version': 3,
                      'price_selection': 'inherit',
                      'effective_price_source': 'normal',
                      'unit_price_minor': s.normalPriceMinorSnapshot,
                      'manual_price_metadata': null,
                    });
              final accumulated = const MeasuredSalePreview().accumulated(
                fresh,
                draft,
              );
              if (s.priceSelection == 'inherit') {
                expect(accumulated, isNotNull);
              } else {
                expect(accumulated, isNull);
              }
            } finally {
              await h.close();
            }
          },
        );
      }
    }
  }
  for (final id in [
    'SALE-v3-mixed',
    'SALE-v3-measured',
    'SALE-v3-only-v2',
    'SALE-v3-only-legacy',
  ]) {
    test(
      '$id historial, informes, costo histórico y ajustes usan lo cobrado',
      () {
        final event = _event(id);
        final payload = VentaConfirmadaPayload.fromJson(event.payload);
        final sale = ConfirmedSaleRepositoryImpl.fromEvent(event);
        expect(sale.pricingContractVersion, 3);
        for (var i = 0; i < sale.items.length; i++) {
          final original = payload.lines[i].snapshot;
          expect(
            SaleDraftSnapshot.fromItem(sale.items[i]).toCapturedJson(),
            original.toCapturedJson(),
          );
          final cost = SaleAdjustmentRules.historicalCostMinor(original);
          expect(
            cost,
            original.standardCostMinor == null
                ? null
                : SalesReportsCalculator.lineCost(
                    sale.items[i],
                    original.standardCostMinor!,
                  ).toInt(),
          );
          final quantity =
              original.quantity ?? original.measuredQuantityAtomic!;
          // Reparto acumulado de devolución: el último tramo agota exactamente el total real.
          final first = SaleAdjustmentRules.cumulative(
            original.totalMinor,
            quantity ~/ 2,
            quantity,
          );
          final all = SaleAdjustmentRules.cumulative(
            original.totalMinor,
            quantity,
            quantity,
          );
          expect(first + (all - first), original.totalMinor);
        }
        final period = ReportPeriod.day(sale.createdAt);
        expect(
          SalesReportsCalculator.ventasTotales(period, [sale]),
          BigInt.from(payload.totalMinor),
        );
        final report = CategorySalesReport.calculate(period, [sale], []);
        expect(
          report.categories
              .expand((c) => c.entries)
              .fold(BigInt.zero, (n, e) => n + e.amountMinor),
          BigInt.from(payload.totalMinor),
        );
        final display = SaleReceiptDisplay(sale);
        for (final l in payload.lines) {
          expect(
            display.semanticLabel,
            contains((l.snapshot.unitPriceMinor / 100).toStringAsFixed(2)),
          );
        }
        expect(display.semanticLabel, isNot(contains('owner-local')));
        expect(display.semanticLabel, isNot(contains('operation_id')));
      },
    );
  }
  testWidgets(
    'ticket imagen e impresión/reimpresión conservan manual y referencia histórica',
    (t) async {
      final sale = ConfirmedSaleRepositoryImpl.fromEvent(
        _event('SALE-v3-measured'),
      );
      for (var attempt = 0; attempt < 2; attempt++) {
        await t.pumpWidget(
          MaterialApp(
            home: SaleReceiptScreen(
              key: ValueKey(attempt),
              saleId: sale.id,
              repository: _Sales(sale),
            ),
          ),
        );
        await pumpReceiptImage(t);
        final image = t.widget<Image>(find.byType(Image));
        final print = t.widget<TicketPrintAction>(
          find.byType(TicketPrintAction),
        );
        expect(image.semanticLabel, contains(r'$90.00 / 1 kg'));
        expect(image.semanticLabel, contains(r'$63.00'));
        expect(print.document!.itemRows, SaleReceiptDisplay(sale).itemRows);
        expect(print.document!.totals, SaleReceiptDisplay(sale).totals);
        expect(image.semanticLabel, isNot(contains('owner-local')));
      }
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );
  testWidgets(
    'Hoy muestra importe confirmado de la mezcla y navega al mismo recibo',
    (t) async {
      final sale = ConfirmedSaleRepositoryImpl.fromEvent(
        _event('SALE-v3-mixed'),
      );
      await t.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: TodaySalesScreen(
              repository: _Sales(sale),
              now: () => sale.createdAt,
            ),
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.textContaining(r'$226.00'), findsWidgets);
      await t.pumpWidget(const SizedBox());
      await t.pumpAndSettle();
    },
  );
}
