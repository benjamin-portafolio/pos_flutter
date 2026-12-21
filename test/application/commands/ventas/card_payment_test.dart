import 'package:pos_flutter/data/local/drift/drift_synced_event_store.dart';
import 'package:pos_flutter/data/local/drift/drift_confirmed_sale_store.dart';
import 'package:pos_flutter/data/repositories/confirmed_sale_repository_impl.dart';
import 'package:pos_flutter/application/sync/handlers/venta_confirmada_event_handler.dart';
import 'package:pos_flutter/presentation/pages/caja/models/sale_receipt_display.dart';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/commands/ventas/confirmar_venta_command.dart';
import 'package:pos_flutter/application/sync/payloads/venta_confirmada_payload.dart';
import 'package:pos_flutter/data/repositories/collection_repository_impl.dart';
import 'package:pos_flutter/data/repositories/transfer_summary_repository_impl.dart';
import 'package:pos_flutter/domain/ventas/card_payment.dart';
import '../../../support/line_pricing_harness.dart';

void main() {
  test(
    'ejemplos, mitad arriba, cero, desbordamiento y rechazo de desglose alterado',
    () {
      final absorb = CardPayment.calculate(
        saleMinor: 10000,
        commissionBps: 400,
        chargeCustomer: false,
      );
      expect(absorb.netMinor, 9600);
      expect(absorb.chargedMinor, 10000);
      final pass = CardPayment.calculate(
        saleMinor: 20000,
        commissionBps: 600,
        chargeCustomer: true,
      );
      expect(pass.chargedMinor, 21277);
      expect(pass.feeMinor, 1277);
      expect(pass.netMinor, 20000);
      expect(
        CardPayment.calculate(
          saleMinor: 1,
          commissionBps: 5000,
          chargeCustomer: false,
        ).feeMinor,
        1,
      );
      expect(
        CardPayment.calculate(
          saleMinor: 20000,
          commissionBps: 0,
          chargeCustomer: true,
        ).netMinor,
        20000,
      );
      expect(
        () => CardPayment.calculate(
          saleMinor: 20000,
          commissionBps: 10000,
          chargeCustomer: true,
        ),
        throwsFormatException,
      );
      expect(
        () => CardPayment.calculate(
          saleMinor: CardPayment.maxMinor,
          commissionBps: 9999,
          chargeCustomer: true,
        ),
        throwsFormatException,
      );
      expect(
        () =>
            CardPayment.fromJson({...pass.toJson(), 'net_minor': 20001}, 20000),
        throwsFormatException,
      );
    },
  );
  for (final mode in AppMode.values) {
    for (final charge in [false, true]) {
      test(
        'cobro, neto bancario, reporte y snapshot inmutable $mode $charge',
        () async {
          final h = LinePricingHarness(mode);
          addTearDown(h.db.close);
          addTearDown(h.config.dispose);
          await h.catalog();
          await h.seed();
          h.config.update(
            h.config.config.copyWith(
              cardPaymentsEnabled: true,
              cardCommissionBps: 600,
              cardChargeCustomer: charge,
            ),
          );
          h.capabilities.values[h.endpoint.baseUrl] = ['card_payments_v1'];
          final draft = await h.db.saleDao.findById(h.saleId);
          final cmd = ConfirmarVentaCommand(
            saleId: h.saleId,
            expectedDraftEventId: draft!.lastEventId!,
            expectedTotalMinor: draft.totalMinor,
            paymentMethod: 'card',
            paymentReference: '  AUTH-6  ',
            cardCommissionBps: 600,
            cardChargeCustomer: charge,
          );
          h.failAfterSaleProjection = true;
          await expectLater(h.sales.confirmar(cmd), throwsStateError);
          expect(await h.db.select(h.db.salePayments).get(), isEmpty);
          expect(await h.db.select(h.db.events).get(), isEmpty);
          h.failAfterSaleProjection = false;
          final id = await h.sales.confirmar(cmd);
          final row = (await h.db.select(h.db.salePayments).get()).single;
          final quote = CardPayment.calculate(
            saleMinor: draft.totalMinor,
            commissionBps: 600,
            chargeCustomer: charge,
          );
          expect(row.amountMinor, draft.totalMinor);
          expect(row.receivedMinor, quote.chargedMinor);
          expect(row.changeMinor, 0);
          expect(jsonDecode(row.cardPaymentJson!), quote.toJson());
          expect(row.reference, 'AUTH-6');
          final event = (await h.db.select(h.db.events).get()).singleWhere(
            (e) => e.eventId == id,
          );
          expect(
            event.deliveryStatus,
            mode == AppMode.standalone ? 'not_required' : 'pending',
          );
          final refs = await h.db.select(h.db.eventRefs).get();
          expect(refs.isEmpty, mode == AppMode.standalone);
          final payload = VentaConfirmadaPayload.fromJson(
            Map<String, Object?>.from(jsonDecode(event.payload) as Map),
          );
          expect(payload.cardPayment!.toJson(), quote.toJson());
          expect(
            () => VentaConfirmadaPayload.fromJson({
              ...payload.toJson(),
              'received_minor': 0,
            }),
            throwsFormatException,
          );
          final confirmed = (await DriftConfirmedSaleStore(
            h.db,
          ).watchConfirmed().first).single;
          final receipt = SaleReceiptDisplay(
            ConfirmedSaleRepositoryImpl.fromEvent(confirmed),
          );
          expect(receipt.paymentLabel, 'Tarjeta');
          expect(receipt.totals.any((r) => r.$1 == 'Tarjeta recibida'), true);
          if (mode == AppMode.serverSync) {
            final remote = confirmed.copyWith(
              baseVersion: 1,
              serverSequence: 100,
              deliveryStatus: 'delivered',
              createdAtServer: DateTime.now(),
            );
            await DriftSyncedEventStore(db: h.db).applySyncedEvents(
              [remote],
              applyEvent: (_) => throw StateError('El eco no debe reaplicar'),
              acknowledgeEcho: (_) => Future.value(),
            );
            expect((await h.db.select(h.db.salePayments).get()).length, 1);
            final other = LinePricingHarness(AppMode.serverSync);
            addTearDown(other.db.close);
            addTearDown(other.config.dispose);
            await other.catalog();
            await DriftSyncedEventStore(db: other.db).applySyncedEvents(
              [remote],
              applyEvent: VentaConfirmadaEventHandler(
                DriftConfirmedSaleStore(other.db),
              ).apply,
              acknowledgeEcho: (_) => Future.value(),
            );
            expect(
              (await other.db.select(other.db.salePayments).get())
                  .single
                  .cardPaymentJson,
              row.cardPaymentJson,
            );
          }
          final now = DateTime.now().millisecondsSinceEpoch;
          final bank = await TransferSummaryRepositoryImpl(
            h.db,
            includeCardNet: true,
          ).watchTransferSummary(fromMs: 0, toMs: now + 10000).first;
          expect(bank.netMinor, BigInt.from(quote.netMinor));
          final transfer = await TransferSummaryRepositoryImpl(
            h.db,
          ).watchTransferSummary(fromMs: 0, toMs: now + 10000).first;
          expect(transfer.movements, isEmpty);
          final collections = await CollectionRepositoryImpl(
            h.db,
          ).watchCollections().first;
          expect(collections.single.method, 'card');
          expect(collections.single.amountMinor, quote.chargedMinor);
          h.config.update(
            h.config.config.copyWith(
              cardCommissionBps: 400,
              cardChargeCustomer: !charge,
            ),
          );
          expect(
            (await h.db.select(h.db.salePayments).get()).single.cardPaymentJson,
            row.cardPaymentJson,
          );
          await expectLater(h.sales.confirmar(cmd), throwsStateError);
          expect((await h.db.select(h.db.salePayments).get()).length, 1);
        },
      );
    }
    test(
      'configuración desactivada y capacidad ausente impiden cobrar $mode',
      () async {
        final h = LinePricingHarness(mode);
        addTearDown(h.db.close);
        addTearDown(h.config.dispose);
        await h.catalog();
        await h.seed();
        final d = (await h.db.saleDao.findById(h.saleId))!;
        final cmd = ConfirmarVentaCommand(
          saleId: h.saleId,
          expectedDraftEventId: d.lastEventId!,
          expectedTotalMinor: d.totalMinor,
          paymentMethod: 'card',
          cardCommissionBps: 600,
        );
        await expectLater(h.sales.confirmar(cmd), throwsStateError);
        expect(await h.db.select(h.db.salePayments).get(), isEmpty);
        if (mode == AppMode.serverSync) {
          h.config.update(
            h.config.config.copyWith(
              cardPaymentsEnabled: true,
              cardCommissionBps: 600,
            ),
          );
          await expectLater(h.sales.confirmar(cmd), throwsStateError);
          expect(await h.db.select(h.db.salePayments).get(), isEmpty);
        }
      },
    );
  }
}
