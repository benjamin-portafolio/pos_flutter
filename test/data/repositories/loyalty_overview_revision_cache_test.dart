import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/repositories/loyalty_overview_repository_impl.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_overview.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_overview_query.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_period.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_rank_order.dart';

import '../../support/loyalty_overview_volume_fixture.dart';
import '../../support/loyalty_redemption_harness.dart';

void main() {
  for (final mode in AppMode.values) {
    test(
      'proyección reutilizada equivale al cálculo nuevo ${mode.storageValue}',
      () async {
        final counter = _Counter();
        final db = AppDatabase.forTesting(
          NativeDatabase.memory().interceptWith(counter),
        );
        final h = LoyaltyRedemptionHarness(mode: mode, database: db);
        final repo = LoyaltyOverviewRepositoryImpl(
          db,
          mode: mode,
          clock: () => LoyaltyOverviewVolumeFixture.now,
        );
        addTearDown(() async {
          await repo.waitForPendingReads();
          await db.close();
          await h.config.dispose();
        });
        await LoyaltyOverviewVolumeFixture(h).build(customers: 16);
        final all = LoyaltyPeriod.custom(
          firstDay: DateTime(2026),
          lastDay: DateTime(2026, 12, 31),
        );
        final queries = [
          LoyaltyOverviewQuery(period: all, pageSize: 5),
          LoyaltyOverviewQuery(period: all, search: '00000015', pageSize: 5),
          for (final order in LoyaltyRankOrder.values)
            LoyaltyOverviewQuery(
              period: all,
              order: order,
              page: 1,
              pageSize: 5,
            ),
          LoyaltyOverviewQuery(period: all, search: 'sin coincidencia'),
          LoyaltyOverviewQuery(period: all, page: 0x7fffffffffffffff),
        ];
        for (var i = 0; i < queries.length; i++) {
          final before = counter.customers;
          final result = await repo.watchOverview(queries[i]).first;
          expect(counter.customers - before, i == 0 ? 1 : 0);
          final fresh = await LoyaltyOverviewRepositoryImpl(
            db,
            mode: mode,
            clock: () => LoyaltyOverviewVolumeFixture.now,
          ).watchOverview(queries[i]).first;
          expect(_value(result), _value(fresh));
        }
      },
    );

    test(
      'invalida revisión, identidad, periodo y vencimiento ${mode.storageValue}',
      () async {
        final counter = _Counter();
        final db = AppDatabase.forTesting(
          NativeDatabase.memory().interceptWith(counter),
        );
        final h = LoyaltyRedemptionHarness(mode: mode, database: db);
        var now = LoyaltyOverviewVolumeFixture.now;
        final repo = LoyaltyOverviewRepositoryImpl(
          db,
          mode: mode,
          clock: () => now,
        );
        addTearDown(() async {
          await repo.waitForPendingReads();
          await db.close();
          await h.config.dispose();
        });
        await LoyaltyOverviewVolumeFixture(h).build(customers: 16);
        final query = LoyaltyOverviewQuery(
          period: LoyaltyPeriod.custom(
            firstDay: DateTime(2026),
            lastDay: DateTime(2026, 12, 31),
          ),
        );
        Future<LoyaltyOverview> read() => repo.watchOverview(query).first;
        await read();
        final first = counter.customers;
        await h.program(7);
        expect((await read()).program!.targetPoints, 7);
        expect(counter.customers, first + 1);
        final revision = await db.select(db.recoveryLocalState).getSingle();
        await db
            .update(db.recoveryLocalState)
            .write(
              const RecoveryLocalStateCompanion(
                generationId: Value('new-test-generation'),
              ),
            );
        expect(
          (await db.select(db.recoveryLocalState).getSingle()).dataRevision,
          revision.dataRevision,
        );
        await read();
        expect(counter.customers, first + 2);
        now = now.add(const Duration(days: 1));
        expect((await read()).context.observedAt, now);
        expect(counter.customers, first + 3);
        now = now.subtract(const Duration(days: 1));
        await read();
        expect(counter.customers, first + 4);
        await repo
            .watchOverview(
              LoyaltyOverviewQuery(period: const LoyaltyPeriod.last30Days()),
            )
            .first;
        expect(counter.customers, first + 5);
      },
    );
  }
}

Object _value(LoyaltyOverview o) => [
  o.period.start,
  o.period.endExclusive,
  o.period.asOf,
  o.program?.toJson(),
  o.metrics.registeredCustomers,
  o.metrics.earningCustomers,
  o.metrics.generatedAtoms,
  o.metrics.evaluatedPurchases,
  o.metrics.readyCustomers,
  o.metrics.redeemedAtoms,
  o.metrics.redemptions,
  o.metrics.currentBalance.available,
  o.metrics.currentBalance.pending,
  o.metrics.currentBalance.blocked,
  o.ranking.totalFiltered,
  o.ranking.totalRanked,
  o.ranking.page,
  o.ranking.pageSize,
  for (final r in o.ranking.rows)
    [
      r.customerId,
      r.nombre,
      r.telefono,
      r.position,
      r.purchases,
      r.netMinor,
      r.generatedAtoms,
      r.currentBalance.available,
      r.currentBalance.pending,
      r.currentBalance.blocked,
      r.lastPurchaseAt,
    ],
  o.context.serverSync,
  o.context.lastFullPullAt,
  o.context.observedAt,
];

class _Counter extends QueryInterceptor {
  int customers = 0;
  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (statement.contains('FROM "clientes"')) customers++;
    return executor.runSelect(statement, args);
  }
}
