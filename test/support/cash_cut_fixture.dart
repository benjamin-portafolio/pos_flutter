import 'package:pos_flutter/domain/caja/cash_session.dart';
import 'package:pos_flutter/domain/caja/cash_cut_report.dart';
import 'package:pos_flutter/domain/ventas/confirmed_sale.dart';
import 'package:pos_flutter/domain/ventas/sale_draft_item.dart';

SaleDraftItem cutItem({
  String id = 'line',
  String variant = 'v1',
  int? pieces = 1,
  int? measured,
  int amount = 2500,
}) => SaleDraftItem(
  id: id,
  variantId: variant,
  productName: 'Refresco',
  variantName: variant,
  quantity: pieces,
  measuredQuantityAtomic: measured,
  unitPriceMinor: 2500,
  priceReferenceQuantityAtomic: measured == null ? null : 1000,
  unitCode: measured == null ? null : 'kg',
  unitSymbol: measured == null ? null : 'kg',
  unitAtomicFactor: measured == null ? null : 1000,
  totalMinor: amount,
);
ConfirmedSale cutSale(
  String id,
  List<SaleDraftItem> items, {
  String method = 'cash',
}) => ConfirmedSale(
  id: id,
  createdAt: DateTime(2026, 12, 24, 10),
  paymentMethod: method,
  totalMinor: items.fold(0, (n, i) => n + i.totalMinor),
  receivedMinor: 0,
  changeMinor: 0,
  currency: 'MXN',
  deliveryStatus: 'not_required',
  reason: null,
  items: items,
);
CashCutReport cutReport([List<ConfirmedSale> sales = const []]) =>
    CashCutReport(
      session: CashSession(
        id: 'cut',
        deviceId: 'terminal',
        openedByUserId: 'user',
        status: 'closed',
        openedAtMs: DateTime(2026, 12, 24, 8).millisecondsSinceEpoch,
        closedAtMs: DateTime(2026, 12, 24, 18).millisecondsSinceEpoch,
        openingMinor: 50000,
        openingEventId: 'open',
        lastEventId: 'close',
        deliveryStatus: 'not_required',
        movements: [],
        closedMovements: [],
        countedMinor: 50000,
        closedIncomeMinor: BigInt.zero,
        closedExpenseMinor: BigInt.zero,
        closedExpectedMinor: BigInt.from(50000),
        closedDifferenceMinor: BigInt.zero,
      ),
      sales: sales,
      movementDescriptions: {},
    );
