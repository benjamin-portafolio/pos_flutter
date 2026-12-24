import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/application/sync/payloads/venta_confirmada_payload.dart';
import '../../support/cash_cut_fixture.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/commands/caja/cerrar_caja_command.dart';
import 'package:pos_flutter/data/repositories/cash_repository_impl.dart';
import 'package:pos_flutter/data/repositories/cash_cut_report_repository_impl.dart';
import 'package:pos_flutter/domain/repositories/confirmed_sale_repository.dart';
import 'package:pos_flutter/domain/ventas/confirmed_sale.dart';
import '../../support/cash_harness.dart';

class _Sales implements ConfirmedSaleRepository {
  _Sales([this.sales = const []]);
  final List<ConfirmedSale> sales;
  @override
  Stream<List<ConfirmedSale>> watchSales() => Stream.value(sales);
}

void main() {
  test(
    'ventas de otra terminal, fuera del turno y recibidas tras el cierre quedan fuera',
    () async {
      final h = CashHarness();
      addTearDown(h.dispose);
      final id = await h.open();
      final now = DateTime.now();
      Future<void> origin(String id, String device, DateTime time) => h
          .db
          .eventDao
          .insertarEvento(
            EventsCompanion.insert(
              eventId: 'event-$id',
              aggregateType: VentaConfirmadaPayload.aggregateType,
              aggregateId: id,
              eventType: VentaConfirmadaPayload.eventType,
              deviceId: device,
              userId: 'user',
              createdAtLocal: time,
              payload: '{}',
            ),
          )
          .then((_) {});
      await origin('own', h.context.deviceId, now);
      await origin('other', 'another-device', now);
      await origin(
        'old',
        h.context.deviceId,
        now.subtract(const Duration(days: 1)),
      );
      await h.cash.cerrar(
        CerrarCajaCommand(sessionId: id, countedMinor: 10000),
      );
      final session = (await CashRepositoryImpl(
        h.db,
      ).watchSession(id).first).single;
      await origin('late', h.context.deviceId, now);
      final repo = CashCutReportRepositoryImpl(
        h.db,
        _Sales([
          for (final id in ['own', 'other', 'old', 'late'])
            cutSale(id, [cutItem()], method: 'transfer'),
        ]),
      );
      final report = await repo.load(session);
      expect(report.sales.map((s) => s.id), ['own']);
      expect(report.session.expectedMinor, BigInt.from(10000));
    },
  );

  test(
    'corte congela salidas y recupera categoría; excluye gastos posteriores',
    () async {
      final h = CashHarness();
      addTearDown(h.dispose);
      final id = await h.open();
      await h.entry(direction: 'out', amount: 2000);
      await h.entry(
        direction: 'out',
        method: 'transfer',
        drawer: false,
        amount: 500,
      );
      await h.cash.cerrar(CerrarCajaCommand(sessionId: id, countedMinor: 8000));
      final session = (await CashRepositoryImpl(
        h.db,
      ).watchSession(id).first).single;
      await h.entry(
        direction: 'out',
        method: 'transfer',
        drawer: false,
        amount: 999,
      );
      final report = await CashCutReportRepositoryImpl(
        h.db,
        _Sales(),
      ).load(session);
      expect(report.session.closedMovements, hasLength(1));
      expect(report.session.expectedMinor, BigInt.from(8000));
      expect(report.movementDescriptions.values, contains('Varios'));
      expect(report.transferExpenses, hasLength(1));
      expect(report.transferExpenses.single.amountMinor, 500);
    },
  );
  test('caja abierta no se presenta como corte definitivo', () async {
    final h = CashHarness();
    addTearDown(h.dispose);
    final id = await h.open();
    final session = (await CashRepositoryImpl(
      h.db,
    ).watchSession(id).first).single;
    await expectLater(
      CashCutReportRepositoryImpl(h.db, _Sales()).load(session),
      throwsStateError,
    );
  });
}
