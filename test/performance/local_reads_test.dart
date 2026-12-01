import 'dart:async';
import 'dart:io';
import 'dart:convert';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/repositories/cash_repository_impl.dart';
import 'package:pos_flutter/data/repositories/sale_adjustment_repository_impl.dart';
import 'package:pos_flutter/application/commands/caja/cerrar_caja_command.dart';
import 'package:pos_flutter/domain/caja/cash_session.dart';
import 'package:pos_flutter/domain/caja/cash_movement.dart';
import 'package:pos_flutter/domain/ventas/adjusted_sale.dart';
import 'package:pos_flutter/presentation/pages/informes/models/report_period.dart';
import 'package:pos_flutter/presentation/pages/informes/models/sales_reports_calculator.dart';
import '../support/cash_harness.dart';
import '../support/sale_adjustment_harness.dart';
import 'support/baseline_cash.dart';
import 'support/baseline_sales.dart';

class _Meter extends QueryInterceptor {
  int queries = 0, rows = 0;
  void reset() {
    queries = 0;
    rows = 0;
  }

  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    final result = await executor.runSelect(statement, args);
    queries++;
    rows += result.length;
    return result;
  }
}

Object movement(CashMovement m) => [
  m.id,
  m.eventId,
  m.direction,
  m.amountMinor,
  m.sourceType,
  m.sourceId,
  m.deliveryStatus,
  m.createdAt,
  m.localSequence,
  m.saleId,
  m.deviceId,
  m.userId,
  m.rejectionReason,
];
Object cash(CashSession s) => [
  s.id,
  s.deviceId,
  s.openedByUserId,
  s.closedByUserId,
  s.status,
  s.openedAtMs,
  s.closedAtMs,
  s.openingMinor,
  s.countedMinor,
  s.notes,
  s.openingEventId,
  s.lastEventId,
  s.deliveryStatus,
  s.rejectionReason,
  s.closedIncomeMinor,
  s.closedExpenseMinor,
  s.closedExpectedMinor,
  s.closedDifferenceMinor,
  s.shared?.toJson(),
  s.movements.map(movement).toList(),
  s.closedMovements?.map(movement).toList(),
  s.regularizations
      .map(
        (r) => [
          r.effectId,
          r.eventId,
          r.deltaMinor,
          r.isRecovery,
          r.deliveryStatus,
          r.affectsExpected,
        ],
      )
      .toList(),
];
Object sale(AdjustedSale s) => [
  s.original.id,
  s.original.totalMinor,
  s.original.createdAt,
  s.original.deliveryStatus,
  s.status,
  s.revision,
  s.officialRevision,
  s.officialStatus,
  s.remainingQuantities,
  s.adjustments
      .map(
        (a) => [
          a.operationId,
          a.eventId,
          a.saleId,
          a.businessDate,
          a.reason,
          a.userId,
          a.deviceId,
          a.occurredAt,
          a.amountMinor,
          a.method,
          a.settlementAction,
          a.deliveryStatus,
          a.officialStatus,
          a.localStatus,
          a.officialRevision,
          a.localRevision,
          a.incidentId,
          a.settlementReference,
          a.cashSessionId,
          a.resolutionEventId,
          a.lines,
          a.physicalEffectIds,
        ],
      )
      .toList(),
];
void main() {
  test(
    'same fixtures: cash snapshots and sale adjustment delivery states',
    () async {
      var applied = 0;
      for (final fixture in adjustmentFixtures()) {
        final h = await SaleAdjustmentHarness.create();
        try {
          await h.seed(fixture);
          await h.replayHistory(fixture);
          if (fixture['valid'] == true) {
            await h.execute(object(fixture['payload']));
            applied++;
          } else {
            await expectLater(
              Future.sync(() => h.execute(object(fixture['payload']))),
              throwsA(anything),
            );
          }
          // An adjustment's business day can differ from the original sale day.
          await h.db.customUpdate(
            "UPDATE sale_adjustments SET business_date = CASE WHEN revision = 1 THEN '2030-01-02' ELSE '2030-02-02' END",
            updates: {h.db.saleAdjustments},
          );
          for (final status in [
            'not_required',
            'delivered',
            'pending',
            'rejected',
            'conflict',
          ]) {
            await h.db.customUpdate(
              'UPDATE events SET delivery_status = ?',
              variables: [Variable(status)],
              updates: {h.db.events},
            );
            final before = await BaselineSaleAdjustmentRepositoryImpl(
              h.db,
            ).watchSales().first;
            final after = await SaleAdjustmentRepositoryImpl(
              h.db,
            ).watchSales().first;
            expect(
              after.map(sale).toList(),
              before.map(sale).toList(),
              reason: '${fixture['name']} $status',
            );
            expect(
              (await CashRepositoryImpl(
                h.db,
              ).watchSessions().first).map(cash).toList(),
              (await BaselineCashRepositoryImpl(
                h.db,
              ).watchSessions().first).map(cash).toList(),
            );
            final period = ReportPeriod.day(DateTime(2030, 1, 2));
            final limited = await SaleAdjustmentRepositoryImpl(
              h.db,
            ).watchSalesInPeriod(period.start, period.endExclusive).first;
            final expected = before.where(
              (s) =>
                  period.contains(s.original.createdAt) ||
                  s.adjustments.any(
                    (a) => period.contains(DateTime.parse(a.businessDate)),
                  ),
            );
            expect(limited.map(sale).toList(), expected.map(sale).toList());
            final fullSales = before
                .map((s) => s.original.withAdjustments(s))
                .toList();
            final periodSales = limited
                .map((s) => s.original.withAdjustments(s))
                .toList();
            expect(
              SalesReportsCalculator.ventasTotales(period, periodSales),
              SalesReportsCalculator.ventasTotales(period, fullSales),
            );
            expect(
              SalesReportsCalculator.documentsInPeriod(
                period,
                periodSales,
              ).map((a) => a.eventId).toList(),
              SalesReportsCalculator.documentsInPeriod(
                period,
                fullSales,
              ).map((a) => a.eventId).toList(),
            );
          }
        } finally {
          await h.close();
        }
      }
      expect(applied, greaterThan(0));
    },
  );

  test(
    'summary subscription reacts to movement and event delivery changes',
    () async {
      final h = CashHarness();
      addTearDown(h.dispose);
      await h.open();
      final repo = CashRepositoryImpl(h.db);
      final initial = Completer<void>();
      final changed = Completer<void>();
      final delivered = Completer<void>();
      final sub = repo.watchSessionSummaries().listen((rows) {
        if (!initial.isCompleted) initial.complete();
        if (rows.single.movements.isNotEmpty && !changed.isCompleted) {
          changed.complete();
        }
        if (rows.single.movements.isNotEmpty &&
            rows.single.movements.single.deliveryStatus == 'delivered' &&
            !delivered.isCompleted) {
          delivered.complete();
        }
      });
      addTearDown(sub.cancel);
      await initial.future;
      await h.entry();
      await changed.future;
      await h.db.customUpdate(
        "UPDATE events SET delivery_status='delivered'",
        updates: {h.db.events},
      );
      await delivered.future;
    },
  );

  test(
    'representative isolated baseline and optimized first emissions',
    () async {
      final dir = await Directory.systemTemp.createTemp('pos-local-reads-');
      final meter = _Meter();
      final db = AppDatabase.forTesting(
        NativeDatabase(File('${dir.path}/bench.sqlite')).interceptWith(meter),
      );
      final h = CashHarness(database: db);
      addTearDown(() async {
        await h.dispose();
        await dir.delete(recursive: true);
      });
      await db.transaction(() async {
        for (var session = 0; session < 47; session++) {
          final id = await h.open();
          final count = session < 46 ? (session < 22 ? 84 : 83) : 166;
          for (var j = 0; j < count; j++) {
            await h.entry();
          }
          if (session < 46) {
            await h.cash.cerrar(
              CerrarCajaCommand(
                sessionId: id,
                countedMinor: 10000 + 2500 * count,
              ),
            );
          }
        }
      });
      Future<T> measure<T>(String name, Future<T> Function() read) async {
        meter.reset();
        final clock = Stopwatch()..start();
        final value = await read();
        clock.stop();
        // No wall-clock assertions: compare values and query counts instead.
        // ignore: avoid_print
        print(
          '$name: ${clock.elapsedMicroseconds / 1000} ms; ${meter.queries} SELECT; ${meter.rows} rows',
        );
        return value;
      }

      final old = await measure(
        'cash before',
        () => BaselineCashRepositoryImpl(db).watchSessions().first,
      );
      final oldQueries = meter.queries;
      final repository = CashRepositoryImpl(db);
      final full = await measure(
        'cash full after',
        () => repository.watchSessions().first,
      );
      expect(full.map(cash).toList(), old.map(cash).toList());
      expect(meter.queries, lessThan(oldQueries));
      final summaries = await measure(
        'cash summaries after',
        () => repository.watchSessionSummaries().first,
      );
      expect(
        summaries.where((s) => !s.isClosed).map(cash).toList(),
        full.where((s) => !s.isClosed).map(cash).toList(),
      );
      for (final s in summaries) {
        expect(
          s.expectedMinor,
          full.singleWhere((f) => f.id == s.id).expectedMinor,
        );
        expect(
          s.differenceMinor,
          full.singleWhere((f) => f.id == s.id).differenceMinor,
        );
      }
      final detail = await measure(
        'cash detail after',
        () => repository
            .watchSession(full.firstWhere((s) => s.isClosed).id)
            .first,
      );
      expect(cash(detail.single), cash(full.firstWhere((s) => s.isClosed)));
      final fixture = adjustmentFixtures().firstWhere(
        (f) => f['name'] == 'transfer_reference_no_drawer',
      );
      final adjustmentHarness = SaleAdjustmentHarness(db, dir);
      for (var i = 1; i <= 9; i++) {
        final encoded = jsonEncode(fixture).replaceAllMapped(
          RegExp(
            r'[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}',
          ),
          (m) => '${i.toRadixString(16).padLeft(8, '0')}${m[0]!.substring(8)}',
        );
        final copy = object(jsonDecode(encoded));
        await adjustmentHarness.seed(copy);
        await adjustmentHarness.execute(object(copy['payload']));
      }
      addTearDown(adjustmentHarness.config.dispose);

      final payload = jsonEncode(fixture['original']);
      await db.transaction(() async {
        for (var i = 0; i < 3855; i++) {
          await db
              .into(db.events)
              .insert(
                EventsCompanion.insert(
                  eventId: 'benchmark-sale-$i',
                  aggregateType: 'sale',
                  aggregateId: 'sale-$i',
                  eventType: 'venta_confirmada',
                  deviceId: 'benchmark',
                  userId: 'benchmark',
                  createdAtLocal: DateTime(
                    2026,
                    10,
                    1,
                  ).add(Duration(days: i % 60)),
                  payload: payload,
                ),
              );
        }
      });
      final salesBefore = await measure(
        'sales before',
        () => BaselineSaleAdjustmentRepositoryImpl(db).watchSales().first,
      );
      final salesAfter = await measure(
        'sales after',
        () => SaleAdjustmentRepositoryImpl(db).watchSales().first,
      );
      expect(salesAfter.map(sale).toList(), salesBefore.map(sale).toList());
      await measure(
        'sales day after',
        () => SaleAdjustmentRepositoryImpl(db)
            .watchSalesInPeriod(DateTime(2026, 11, 1), DateTime(2026, 11, 2))
            .first,
      );
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
