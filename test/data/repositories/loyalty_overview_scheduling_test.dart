import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/drift/lazy_background_read_connection.dart';
import 'package:pos_flutter/data/repositories/loyalty_overview_repository_impl.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_overview_query.dart';

import '../../support/loyalty_redemption_harness.dart';

void main() {
  test(
    'conexión de fondo: cancelar y consultar durante una lectura no retiene la reserva',
    () async {
      final directory = await Directory(
        'build/p32-regression',
      ).create(recursive: true);
      final temp = await directory.createTemp('background-');
      final db = AppDatabase.forTesting(
        lazyBackgroundReadConnection(
          () => NativeDatabase.createBackgroundConnection(
            File('${temp.path}/fixture.sqlite'),
          ),
        ),
      );
      final h = LoyaltyRedemptionHarness(database: db);
      addTearDown(() async {
        await db.close();
        await h.config.dispose();
        await temp.delete(recursive: true);
      });
      await h.prepare();
      await h.earn();
      var started = Completer<void>();
      final repo = LoyaltyOverviewRepositoryImpl(
        db,
        mode: AppMode.standalone,
        clock: () {
          if (!started.isCompleted) started.complete();
          return DateTime.now();
        },
      );
      for (var i = 0; i < 5; i++) {
        started = Completer<void>();
        final sub = repo.watchOverview(LoyaltyOverviewQuery()).listen((_) {});
        await started.future.timeout(const Duration(seconds: 5));
        await Future<void>.delayed(const Duration(milliseconds: 5));
        await sub.cancel();
        await db
            .customSelect('SELECT 1')
            .get()
            .timeout(const Duration(seconds: 5));
      }
      expect(
        (await repo
                .watchOverview(LoyaltyOverviewQuery())
                .first
                .timeout(const Duration(seconds: 5)))
            .metrics
            .registeredCustomers,
        1,
      );
    },
  );
  for (final mode in AppMode.values) {
    test(
      'serializa lectores y descarta filtros cancelados ${mode.storageValue}',
      () async {
        final gate = _ReadGate();
        final db = AppDatabase.forTesting(
          NativeDatabase.memory().interceptWith(gate),
        );
        final h = LoyaltyRedemptionHarness(mode: mode, database: db);
        addTearDown(db.close);
        addTearDown(h.config.dispose);
        await h.prepare();
        await h.earn();
        final first = LoyaltyOverviewRepositoryImpl(db, mode: mode);
        final second = LoyaltyOverviewRepositoryImpl(db, mode: mode);
        gate.block = true;
        final delivered = <String>[];
        final initial = first
            .watchOverview(LoyaltyOverviewQuery())
            .listen((_) => delivered.add('initial'));
        await gate.started.future.timeout(const Duration(seconds: 10));
        for (var i = 0; i < 20; i++) {
          final discarded = second
              .watchOverview(LoyaltyOverviewQuery(search: 'obsolete-$i'))
              .listen((_) => delivered.add('obsolete'));
          await Future<void>.delayed(const Duration(milliseconds: 2));
          await discarded.cancel();
        }
        final latest = second
            .watchOverview(LoyaltyOverviewQuery(search: 'Ana'))
            .first;
        await Future<void>.delayed(const Duration(milliseconds: 20));
        expect(gate.customerReads, 1);
        await initial.cancel();
        gate.release.complete();
        final value = await latest.timeout(const Duration(seconds: 10));
        expect(value.ranking.rows.single.nombre, 'Ana');
        expect(delivered, isEmpty);
        expect(gate.customerReads, 2);
        await Future<void>.delayed(const Duration(milliseconds: 30));
        final after = gate.customerReads;
        db.notifyUpdates({TableUpdate.onTable(db.clientes)});
        await Future<void>.delayed(const Duration(milliseconds: 30));
        expect(gate.customerReads, after);
      },
    );
  }
}

class _ReadGate extends QueryInterceptor {
  bool block = false;
  int customerReads = 0;
  final started = Completer<void>(), release = Completer<void>();
  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) async {
    if (block && statement.contains('FROM "clientes"')) {
      customerReads++;
      if (customerReads == 1) {
        started.complete();
        await release.future;
      }
    }
    return executor.runSelect(statement, args);
  }
}
