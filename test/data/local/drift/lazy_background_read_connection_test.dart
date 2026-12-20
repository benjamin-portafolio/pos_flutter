import 'dart:async';
import 'dart:io';

import 'package:drift/drift.dart';
import 'package:drift/isolate.dart';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/drift/lazy_background_read_connection.dart';
import 'package:pos_flutter/data/repositories/loyalty_overview_repository_impl.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_overview_query.dart';

import '../../../support/loyalty_redemption_harness.dart';

void main() {
  test(
    'cerrar sin consultar conserva apertura perezosa y no crea SQLite',
    () async {
      var opened = 0;
      final db = AppDatabase.forTesting(
        lazyBackgroundReadConnection(() {
          opened++;
          return DatabaseConnection(NativeDatabase.memory());
        }),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));
      await db.close();
      expect(opened, 0);
    },
  );

  test(
    'fallo al abrir llega a la consulta sin error huérfano de metadatos',
    () async {
      final connection = lazyBackgroundReadConnection(
        () => throw StateError('isolated failure'),
      );
      final db = AppDatabase.forTesting(NativeDatabase.memory());
      await expectLater(connection.ensureOpen(db), throwsStateError);
      expect(await connection.connectionData, null);
      try {
        await connection.close();
      } on StateError {
        // LazyDatabase conserva el error de apertura también al cerrar.
      }
      await db.close();
    },
  );

  for (final mode in AppMode.values) {
    test(
      'lectura directa y escritura reactiva conservan conexión ${mode.storageValue}',
      () async {
        final base = await Directory(
          'build/p32-regression',
        ).create(recursive: true);
        final temp = await base.createTemp('direct-');
        final connection = lazyBackgroundReadConnection(
          () => NativeDatabase.createBackgroundConnection(
            File('${temp.path}/fixture.sqlite'),
          ),
        );
        final counter = _Queries();
        final db = AppDatabase.forTesting(
          DatabaseConnection(
            connection.executor.interceptWith(counter),
            connectionData: connection.connectionData,
            streamQueries: connection.streamQueries,
          ),
        );
        final h = LoyaltyRedemptionHarness(mode: mode, database: db);
        final repo = LoyaltyOverviewRepositoryImpl(db, mode: mode);
        addTearDown(() async {
          await repo.waitForPendingReads();
          await db.close();
          await h.config.dispose();
          await temp.delete(recursive: true);
        });
        await h.prepare();
        await h.earn();
        final data = await connection.connectionData;
        expect(data, isA<DriftIsolate>());
        expect(identical(await db.serializableConnection(), data), isTrue);
        counter.customerReads = 0;
        final stream = StreamIterator(
          repo.watchOverview(LoyaltyOverviewQuery()),
        );
        try {
          expect(
            await stream.moveNext().timeout(const Duration(seconds: 10)),
            isTrue,
          );
          expect(stream.current.metrics.registeredCustomers, 1);
          // La consulta de clientes ocurrió en el worker; no atravesó UI.
          expect(counter.customerReads, 0);
          await h.program(7);
          for (
            var i = 0;
            stream.current.program?.targetPoints != 7 && i < 10;
            i++
          ) {
            expect(
              await stream.moveNext().timeout(const Duration(seconds: 10)),
              isTrue,
            );
          }
          expect(stream.current.program!.targetPoints, 7);
        } finally {
          await stream.cancel();
        }
        expect(
          (await repo.watchOverview(LoyaltyOverviewQuery()).first)
              .metrics
              .registeredCustomers,
          1,
        );
        expect(counter.customerReads, 0);
      },
    );
  }
}

class _Queries extends QueryInterceptor {
  int customerReads = 0;
  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    if (statement.contains('FROM "clientes"')) customerReads++;
    return executor.runSelect(statement, args);
  }
}
