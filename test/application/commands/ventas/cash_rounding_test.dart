import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/commands/caja/abrir_caja_command.dart';
import 'package:pos_flutter/application/commands/caja/cerrar_caja_command.dart';
import 'package:pos_flutter/application/commands/ventas/confirmar_venta_command.dart';
import 'package:pos_flutter/application/sync/payloads/venta_confirmada_payload.dart';
import 'package:pos_flutter/application/tickets/cash_cut_tickets.dart';
import 'package:pos_flutter/data/local/drift/drift_confirmed_sale_store.dart';
import 'package:pos_flutter/data/repositories/cash_cut_report_repository_impl.dart';
import 'package:pos_flutter/data/repositories/cash_repository_impl.dart';
import 'package:pos_flutter/data/repositories/confirmed_sale_repository_impl.dart';
import 'package:pos_flutter/domain/ventas/cash_rounding.dart';
import 'package:pos_flutter/presentation/pages/caja/models/sale_receipt_display.dart';
import '../../../support/line_pricing_harness.dart';
import '../../../support/cash_rounding_fixture.dart';

void main() {
  test('configuración legada apagada; guardar y reabrir conserva elección', () {
    expect(AppConfig.fromJson({}).cashRoundingEnabled, false);
    expect(
      AppConfig.fromJson(
        AppConfig.initial.copyWith(cashRoundingEnabled: true).toJson(),
      ).cashRoundingEnabled,
      true,
    );
  });
  test('límites half-up e integridad de centavos', () {
    for (final (amount, adjustment) in [
      (0, 0),
      (1, -1),
      (49, -49),
      (50, 50),
      (99, 1),
      (100, 0),
      (12549, -49),
      (12550, 50),
      (12570, 30),
    ]) {
      expect(CashRounding.adjustment(amount), adjustment);
    }
    expect(() => CashRounding.adjustment(-1), throwsFormatException);
    expect(
      () => CashRounding.adjustment(9007199254740991),
      throwsFormatException,
    );
  });
  for (final mode in AppMode.values) {
    for (final amount in [49, 50, 12549, 12550, 12570, 12600]) {
      test(
        'cobro, cambio, corte separado y total original inmutable $mode $amount',
        () async {
          final h = LinePricingHarness(mode, withCash: true);
          addTearDown(h.close);
          await seedAmount(h, amount);
          h.config.update(h.config.config.copyWith(cashRoundingEnabled: true));
          h.capabilities.values[h.endpoint.baseUrl] = ['cash_rounding_v1'];
          h.capabilities.throwOnRead = mode == AppMode.standalone;
          final sessionId = pricingId(700);
          await h.cash.abrir(
            AbrirCajaCommand(sessionId: sessionId, openingMinor: 10000),
          );
          final draft = (await h.db.saleDao.findById(h.saleId))!;
          final adjustment = CashRounding.adjustment(amount);
          final charged = amount + adjustment;
          final cmd = ConfirmarVentaCommand(
            saleId: h.saleId,
            expectedDraftEventId: draft.lastEventId!,
            expectedTotalMinor: amount,
            expectedCashRoundingMinor: adjustment,
            receivedMinor: 20000,
          );
          h.failAfterSaleProjection = true;
          await expectLater(h.sales.confirmar(cmd), throwsStateError);
          expect(await h.db.select(h.db.salePayments).get(), isEmpty);
          expect(await h.db.select(h.db.cashMovements).get(), isEmpty);
          h.failAfterSaleProjection = false;
          await h.sales.confirmar(cmd);
          final payment = (await h.db.select(h.db.salePayments).get()).single;
          expect(payment.amountMinor, amount);
          expect(payment.cashRoundingMinor, adjustment);
          expect(payment.changeMinor, 20000 - charged);
          expect((await h.db.saleDao.findById(h.saleId))!.totalMinor, amount);
          final event = (await h.db.select(h.db.events).get()).singleWhere(
            (e) => e.eventType == VentaConfirmadaPayload.eventType,
          );
          final payload = VentaConfirmadaPayload.fromJson(
            object(jsonDecode(event.payload)),
          );
          expect(payload.totalMinor, amount);
          expect(payload.cashAmountMinor, charged);
          expect(
            event.deliveryStatus,
            mode == AppMode.standalone ? 'not_required' : 'pending',
          );
          expect(
            (await h.db.select(h.db.eventRefs).get()).isEmpty,
            mode == AppMode.standalone,
          );
          if (mode == AppMode.standalone) expect(h.capabilities.reads, 0);
          expect(
            () => VentaConfirmadaPayload.fromJson({
              ...payload.toJson(),
              'cash_rounding_minor': adjustment + 1,
            }),
            throwsFormatException,
          );
          expect(
            () => VentaConfirmadaPayload.fromJson({
              ...payload.toJson(),
              'payment_method': 'transfer',
            }),
            throwsFormatException,
          );
          final sales = ConfirmedSaleRepositoryImpl(
            DriftConfirmedSaleStore(h.db),
          );
          final sale = (await sales.watchSales().first).single;
          expect(
            SaleReceiptDisplay(sale).totals,
            contains((
              'Subtotal',
              '\$${amount ~/ 100}.${(amount % 100).toString().padLeft(2, '0')}',
            )),
          );
          final movements = await h.cashStore.movements(sessionId);
          expect(movements.fold(0, (int n, m) => n + m.amountMinor), charged);
          await h.cash.cerrar(
            CerrarCajaCommand(
              sessionId: sessionId,
              countedMinor: 10000 + charged,
            ),
          );
          final session = (await CashRepositoryImpl(
            h.db,
          ).watchSession(sessionId).first).single;
          final report = await CashCutReportRepositoryImpl(
            h.db,
            sales,
          ).load(session);
          expect(report.sales.single.totalMinor, amount);
          expect(report.sales.single.cashRoundingMinor, adjustment);
          expect(session.expectedMinor, BigInt.from(10000 + charged));
          expect(session.differenceMinor, BigInt.zero);
          final totals = CashCutTickets(report).summary.totals;
          expect(
            totals.singleWhere((r) => r.$1 == 'Ventas brutas').$2,
            CashCutTickets.money(BigInt.from(amount)),
          );
          expect(
            totals
                .singleWhere((r) => r.$1 == 'Ajuste por redondeo de efectivo')
                .$2,
            CashCutTickets.money(BigInt.from(adjustment)),
          );
          h.config.update(h.config.config.copyWith(cashRoundingEnabled: false));
          final reread = await CashCutReportRepositoryImpl(
            h.db,
            sales,
          ).load(session);
          expect(CashCutTickets(reread).summary.totals, totals);
        },
      );
    }
    test(
      'apagado conserva centavos; configuración obsoleta no cobra $mode',
      () async {
        final h = LinePricingHarness(mode, withCash: true);
        addTearDown(h.close);
        await seedAmount(h, 12570);
        await h.cash.abrir(
          AbrirCajaCommand(sessionId: pricingId(701), openingMinor: 0),
        );
        final draft = (await h.db.saleDao.findById(h.saleId))!;
        final cmd = ConfirmarVentaCommand(
          saleId: h.saleId,
          expectedDraftEventId: draft.lastEventId!,
          expectedTotalMinor: 12570,
          receivedMinor: 12570,
        );
        h.config.update(h.config.config.copyWith(cashRoundingEnabled: true));
        await expectLater(h.sales.confirmar(cmd), throwsStateError);
        expect(await h.db.select(h.db.salePayments).get(), isEmpty);
        h.config.update(h.config.config.copyWith(cashRoundingEnabled: false));
        await h.sales.confirmar(cmd);
        final p = (await h.db.select(h.db.salePayments).get()).single;
        expect(p.cashRoundingMinor, null);
        expect(p.changeMinor, 0);
        expect(
          (await h.cashStore.movements(pricingId(701))).single.amountMinor,
          12570,
        );
      },
    );
  }
  test(
    'servidor sin capacidad no admite captura, ni siquiera con importe entero',
    () async {
      final h = LinePricingHarness(AppMode.serverSync, withCash: true);
      addTearDown(h.close);
      await seedAmount(h, 12600);
      h.config.update(h.config.config.copyWith(cashRoundingEnabled: true));
      await h.cash.abrir(
        AbrirCajaCommand(sessionId: pricingId(702), openingMinor: 0),
      );
      final d = (await h.db.saleDao.findById(h.saleId))!;
      await expectLater(
        h.sales.confirmar(
          ConfirmarVentaCommand(
            saleId: h.saleId,
            expectedDraftEventId: d.lastEventId!,
            expectedTotalMinor: d.totalMinor,
            expectedCashRoundingMinor: 0,
          ),
        ),
        throwsStateError,
      );
      expect(await h.db.select(h.db.salePayments).get(), isEmpty);
    },
  );
}
