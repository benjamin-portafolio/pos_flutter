import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/repositories/loyalty_overview_repository_impl.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_overview.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_overview_query.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_period.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_rank_order.dart';
import 'package:pos_flutter/domain/repositories/loyalty_overview_repository.dart';
import 'package:pos_flutter/presentation/pages/gestion_clientes/customer_cards/loyalty_overview_screen.dart';

import '../../../../support/loyalty_overview_volume_fixture.dart';
import '../../../../support/loyalty_redemption_harness.dart';

void main() {
  const customers = int.fromEnvironment('S4_CUSTOMERS', defaultValue: 16);
  const output = String.fromEnvironment('S4_EVIDENCE_DIR');
  setUpAll(() async {
    for (final font in [
      ('Roboto', const String.fromEnvironment('S4_VISUAL_FONT')),
      ('MaterialIcons', const String.fromEnvironment('S4_VISUAL_ICONS')),
    ]) {
      if (font.$2.isEmpty) continue;
      await (FontLoader(font.$1)..addFont(
            File(font.$2).readAsBytes().then((b) => ByteData.sublistView(b)),
          ))
          .load();
    }
  });
  for (final mode in AppMode.values) {
    testWidgets(
      'S4 SQLite, volumen y pantalla ${mode.storageValue}',
      (tester) async {
        final counter = _Queries();
        final db = AppDatabase.forTesting(
          NativeDatabase.memory().interceptWith(counter),
        );
        final h = LoyaltyRedemptionHarness(mode: mode, database: db);
        final fixture = LoyaltyOverviewVolumeFixture(h);
        await tester.runAsync(() => fixture.build(customers: customers));
        addTearDown(() async {
          await tester.runAsync(db.close);
          await h.config.dispose();
        });
        expect(fixture.counts['clientes'], customers);
        expect(fixture.counts['sales'], customers * 10);
        expect(fixture.counts['sale_adjustments'], customers * 2);
        expect(fixture.counts['credit_sales'], customers * 3);
        if (mode == AppMode.standalone) {
          expect(fixture.counts['event_refs'], 0);
          expect(
            await tester.runAsync(
              () => db
                  .customSelect(
                    "SELECT COUNT(*) n FROM events WHERE delivery_status != 'not_required'",
                  )
                  .getSingle()
                  .then((r) => r.read<int>('n')),
            ),
            0,
          );
        }
        final repo = _ObservedRepository(
          LoyaltyOverviewRepositoryImpl(
            db,
            mode: mode,
            clock: () => LoyaltyOverviewVolumeFixture.now,
          ),
        );
        final measurements = <String, List<Map<String, Object?>>>{};
        final all = LoyaltyPeriod.custom(
          firstDay: DateTime(2026, 1),
          lastDay: DateTime(2026, 12, 31),
        );
        final initial = LoyaltyOverviewQuery(period: all);
        Future<LoyaltyOverview> measure(
          String label,
          LoyaltyOverviewQuery query,
        ) async {
          counter.selects = 0;
          final watch = Stopwatch()..start();
          final value = await repo.watchOverview(query).first;
          (measurements[label] ??= []).add({
            'microseconds': watch.elapsedMicroseconds,
            'selects': counter.selects,
            'registered': value.metrics.registeredCustomers,
            'ranked': value.ranking.totalRanked,
            'filtered': value.ranking.totalFiltered,
          });
          return value;
        }

        await tester.runAsync(() async {
          await db.customStatement('PRAGMA query_only=ON');
          final first = await measure(
            'first_summary_after_preparation',
            initial,
          );
          expect(first.ranking.totalRanked, customers);
          // Nueve compras vigentes por persona; la devolución total no borra earn.
          expect(first.ranking.rows.first.purchases, 9);
          expect(first.metrics.evaluatedPurchases, customers * 8);
          for (var i = 0; i < 5; i++) {
            await measure('same_query_warm', initial);
          }
          for (var i = 0; i < 3; i++) {
            final found = await measure(
              'phone_outside_first_page',
              initial.withFilters(
                search: (customers - 1).toString().padLeft(8, '0'),
              ),
            );
            expect(
              found.ranking.rows.single.customerId,
              fixture.customerIds.last,
            );
            expect(found.ranking.rows.single.position, customers);
            await measure(
              'period_last30days',
              initial.withFilters(period: const LoyaltyPeriod.last30Days()),
            );
            await measure(
              'order_generated',
              initial.withFilters(order: LoyaltyRankOrder.generatedPoints),
            );
            await measure('page_2', initial.atPage(1));
          }
        });
        final fingerprintBefore = await tester.runAsync(() => _contents(db));
        final capReads = h.capabilities.reads;
        var network = 0;
        await tester.binding.setSurfaceSize(const Size(1440, 1100));
        addTearDown(() => tester.binding.setSurfaceSize(null));
        Future<void> ready(int expectedEmissions) async {
          for (var i = 0; i < 2000; i++) {
            await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 10)),
            );
            await tester.pump(const Duration(milliseconds: 16));
            if (repo.emissions >= expectedEmissions) {
              await tester.pumpAndSettle();
              return;
            }
          }
          fail('La pantalla no terminó su consulta local');
        }

        Future<void> uiMeasure(
          String label,
          Future<void> Function() action,
        ) async {
          final expectedEmissions = repo.emissions + 1;
          final watch = Stopwatch()..start();
          await action();
          await ready(expectedEmissions);
          (measurements[label] ??= []).add({
            'microseconds': watch.elapsedMicroseconds,
          });
          expect(tester.takeException(), isNull);
          expect(repo.active, 1);
          expect(repo.longTimers.where((t) => t.isActive).length, 1);
        }

        Widget screen() => RepaintBoundary(
          key: const Key('volume_capture'),
          child: MaterialApp(home: LoyaltyOverviewScreen(repository: repo)),
        );
        await HttpOverrides.runZoned(
          () async {
            for (var navigation = 0; navigation < 3; navigation++) {
              await uiMeasure(
                'ui_open_to_data',
                () => tester.pumpWidget(screen()),
              );
              if (navigation == 0 && output.isNotEmpty) {
                await _capture(
                  tester,
                  output,
                  '${mode.storageValue}-$customers-header',
                );
              }
              await _visible(tester, find.byKey(const Key('loyalty_search')));
              await uiMeasure(
                'ui_phone_to_data',
                () => tester.enterText(
                  find.byKey(const Key('loyalty_search')),
                  (customers - 1).toString().padLeft(8, '0'),
                ),
              );
              await _visible(tester, find.text('Ver cliente'));
              if (navigation == 0 && output.isNotEmpty) {
                await _capture(
                  tester,
                  output,
                  '${mode.storageValue}-$customers-phone-result',
                );
              }
              expect(
                find.text(
                  'Cliente ${(customers - 1).toString().padLeft(5, '0')}',
                ),
                findsOneWidget,
              );
              await _visible(tester, find.byKey(const Key('loyalty_search')));
              await uiMeasure('ui_rapid_filters_to_last_data', () async {
                for (final search in ['0', '00', '000', 'x', '', '00000000']) {
                  await tester.enterText(
                    find.byKey(const Key('loyalty_search')),
                    search,
                  );
                  await tester.pump();
                }
              });
              await _visible(tester, find.text('Ver cliente'));
              expect(find.text('Cliente 00000'), findsOneWidget);
              await _visible(tester, find.byKey(const Key('loyalty_search')));
              await uiMeasure(
                'ui_clear_search',
                () => tester.enterText(
                  find.byKey(const Key('loyalty_search')),
                  '',
                ),
              );
              await _visible(tester, find.text('Más compras'));
              await uiMeasure('ui_order_to_data', () async {
                await tester.tap(find.text('Más compras'));
                await tester.pumpAndSettle();
                await tester.tap(find.text('Más puntos generados').last);
              });
              await _visible(tester, find.byKey(const Key('loyalty_next')));
              await uiMeasure(
                'ui_page_to_data',
                () => tester.tap(find.byKey(const Key('loyalty_next'))),
              );
              await _visible(tester, find.text('Este mes'));
              await uiMeasure('ui_period_to_data', () async {
                await tester.tap(find.text('Este mes'));
                await tester.pumpAndSettle();
                await tester.tap(find.text('Últimos 30 días').last);
              });
              await uiMeasure(
                'ui_refresh_to_data',
                () => tester.tap(find.byTooltip('Actualizar lectura local')),
              );
              // Cierra durante la consulta, con una entrega potencialmente pendiente.
              await _visible(tester, find.byKey(const Key('loyalty_search')));
              await tester.enterText(
                find.byKey(const Key('loyalty_search')),
                'cerrar',
              );
              final close = Stopwatch()..start();
              await tester.pumpWidget(const SizedBox.shrink());
              await tester.pumpAndSettle();
              await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 50)),
              );
              (measurements['ui_close_during_read'] ??= []).add({
                'microseconds': close.elapsedMicroseconds,
              });
              expect(repo.active, 0);
              expect(repo.longTimers.where((t) => t.isActive), isEmpty);
              expect(tester.takeException(), isNull);
            }
          },
          createHttpClient: (_) {
            network++;
            throw StateError('Red inesperada');
          },
        );
        expect(network, 0);
        expect(h.capabilities.reads, capReads);
        final readonlyCapabilityReads = h.capabilities.reads - capReads;
        var drained = false;
        unawaited(
          (repo.inner as LoyaltyOverviewRepositoryImpl)
              .waitForPendingReads()
              .then((_) => drained = true),
        );
        for (var i = 0; !drained && i < 500; i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        expect(drained, isTrue);
        expect(await tester.runAsync(() => _contents(db)), fingerprintBefore);
        expect(repo.peak, 1);
        // La cancelación elimina observador/timer; una lectura ya en curso puede
        // terminar. Se drena antes de medir nuevas consultas por invalidación.
        // Invalida explícitamente después de cerrar: no deben quedar observadores.
        await tester.runAsync(() async {
          counter.selects = 0;
          db.notifyUpdates({TableUpdate.onTable(db.clientes)});
          await Future<void>.delayed(const Duration(milliseconds: 30));
          expect(counter.selects, 0);
          await db.customStatement('PRAGMA query_only=OFF');
        });
        // Escritura explícita del flujo existente, separada del recorrido query_only.
        await uiMeasure(
          'ui_reopen_for_explicit_write',
          () => tester.pumpWidget(screen()),
        );
        var done = false;
        Object? writeError;
        final reactive = Stopwatch()..start();
        final emissions = repo.emissions;
        await tester.runAsync(() async {
          unawaited(
            h
                .program(7)
                .then(
                  (_) {
                    done = true;
                  },
                  onError: (Object e) {
                    writeError = e;
                    done = true;
                  },
                ),
          );
        });
        for (
          var i = 0;
          i < 2000 && (!done || repo.emissions == emissions);
          i++
        ) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump(const Duration(milliseconds: 16));
        }
        if (writeError != null) throw writeError!;
        expect(done, isTrue);
        expect(repo.emissions, greaterThan(emissions));
        await tester.pumpAndSettle();
        expect(find.text('Meta vigente: 7 puntos'), findsOneWidget);
        measurements['ui_explicit_program_write_to_reactive_data'] = [
          {'microseconds': reactive.elapsedMicroseconds},
        ];
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)),
        );
        expect(repo.active, 0);
        expect(repo.longTimers.where((t) => t.isActive), isEmpty);
        final report = {
          'mode': mode.storageValue,
          'customers': customers,
          'confirmed_sales': customers * 10,
          'execution':
              'flutter test debug headless / NativeDatabase.memory / real repository and screen',
          'poll_interval_ms': 10,
          'fixture_preparation_us': fixture.preparationMicros,
          'table_counts': fixture.counts,
          'measurements': measurements,
          'peak_summary_subscriptions': repo.peak,
          'remaining_summary_subscriptions': repo.active,
          'peak_summary_timers': repo.peakTimers,
          'remaining_summary_timers': repo.longTimers
              .where((t) => t.isActive)
              .length,
          'all_tables_identical_after_readonly_ui': true,
          'http_client_attempts_readonly': network,
          'capability_reads_readonly': readonlyCapabilityReads,
        };
        if (output.isNotEmpty) {
          await tester.runAsync(() async {
            await Directory(output).create(recursive: true);
            await File(
              '$output/volume-${mode.storageValue}-$customers.json',
            ).writeAsString(const JsonEncoder.withIndent('  ').convert(report));
          });
        }
        // ignore: avoid_print
        print(jsonEncode(report));
      },
      timeout: const Timeout(Duration(minutes: 15)),
    );
  }
}

Future<Map<String, String>> _contents(AppDatabase db) async {
  final tables = await db
      .customSelect(
        "SELECT name FROM sqlite_master WHERE type='table' ORDER BY name",
      )
      .get();
  return {
    for (final table in tables)
      table.read<String>('name'): sha256
          .convert(
            utf8.encode(
              jsonEncode(
                (await db
                        .customSelect(
                          'SELECT * FROM "${table.read<String>('name')}" ORDER BY rowid',
                        )
                        .get())
                    .map((r) => r.data)
                    .toList(),
              ),
            ),
          )
          .toString(),
  };
}

class _Queries extends QueryInterceptor {
  int selects = 0;
  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    selects++;
    return executor.runSelect(statement, args);
  }
}

/// Instrumenta la vida de streams/timers reales sin sustituir consultas ni datos.
class _ObservedRepository implements LoyaltyOverviewRepository {
  _ObservedRepository(this.inner);
  final LoyaltyOverviewRepository inner;
  int active = 0, peak = 0, emissions = 0, peakTimers = 0;
  final longTimers = <Timer>[];
  @override
  Stream<LoyaltyOverview> watchOverview(LoyaltyOverviewQuery query) {
    late StreamController<LoyaltyOverview> controller;
    StreamSubscription<LoyaltyOverview>? subscription;
    controller = StreamController(
      onListen: () {
        active++;
        if (active > peak) peak = active;
        runZoned(
          () {
            subscription = inner
                .watchOverview(query)
                .listen(
                  (v) {
                    emissions++;
                    controller.add(v);
                  },
                  onError: controller.addError,
                  onDone: controller.close,
                );
          },
          zoneSpecification: ZoneSpecification(
            createTimer: (self, parent, zone, duration, callback) {
              final timer = parent.createTimer(zone, duration, callback);
              if (duration > const Duration(minutes: 1)) {
                longTimers.add(timer);
                final live = longTimers.where((t) => t.isActive).length;
                if (live > peakTimers) peakTimers = live;
              }
              return timer;
            },
          ),
        );
      },
      onCancel: () async {
        await subscription?.cancel();
        active--;
      },
    );
    return controller.stream;
  }
}

Future<void> _visible(WidgetTester tester, Finder finder) async {
  if (finder.evaluate().isEmpty) {
    tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position
        .jumpTo(0);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      finder,
      400,
      scrollable: find.byType(Scrollable).first,
      maxScrolls: 80,
    );
  }
  await tester.ensureVisible(finder);
  await tester.pumpAndSettle();
}

Future<void> _capture(
  WidgetTester tester,
  String directory,
  String name,
) async {
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const Key('volume_capture')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      await Directory('$directory/capturas-sqlite').create(recursive: true);
      await File(
        '$directory/capturas-sqlite/$name.png',
      ).writeAsBytes(bytes.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}
