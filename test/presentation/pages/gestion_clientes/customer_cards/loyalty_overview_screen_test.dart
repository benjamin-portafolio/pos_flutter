import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_points_average.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_rank_order.dart';
import 'package:pos_flutter/presentation/pages/gestion_clientes/customer_cards/loyalty_overview_screen.dart';
import 'package:pos_flutter/presentation/pages/gestion_clientes/customer_cards/overview/loyalty_overview_display.dart';

import '../../../../support/loyalty_overview_ui_fixture.dart';

void main() {
  // Capturas opcionales con fuentes reales; la suite normal no depende del host.
  setUpAll(() async {
    const fontPath = String.fromEnvironment('S3_VISUAL_FONT');
    const iconsPath = String.fromEnvironment('S3_VISUAL_ICONS');
    for (final font in [('Roboto', fontPath), ('MaterialIcons', iconsPath)]) {
      if (font.$2.isEmpty) continue;
      final loader = FontLoader(font.$1)
        ..addFont(
          File(
            font.$2,
          ).readAsBytes().then((bytes) => ByteData.sublistView(bytes)),
        );
      await loader.load();
    }
  });
  test('promedio exacto, magnitudes grandes, mitades y signos', () {
    String average(String atoms, int count) => LoyaltyOverviewDisplay.average(
      LoyaltyPointsAverage(
        numeratorAtoms: BigInt.parse(atoms),
        denominatorPurchases: BigInt.from(count),
      ),
    );
    expect(average('3000000000', 3), '10.00');
    expect(average('1000000', 3), '0.00');
    expect(average('1500000', 3), '0.01');
    expect(average('-1500000', 3), '-0.01');
    expect(average('-1', 3), '-0.00');
    expect(average('900719925474099112345678', 1), '9007199254740991.12');
  });

  testWidgets('carga, error sin ceros, reintento y recuperación del stream', (
    tester,
  ) async {
    final repo = await _pump(tester);
    expect(find.byType(CircularProgressIndicator), findsOneWidget);
    repo.controllers.last.addError(StateError('consulta'));
    await tester.pump();
    expect(
      find.text('No se pudo cargar el resumen de puntos.'),
      findsOneWidget,
    );
    expect(find.text('Clientes registrados'), findsNothing);
    await _tap(tester, find.text('Reintentar'));
    expect(repo.cancellations, 1);
    repo.emit(overviewFixture());
    await tester.pump();
    expect(find.text('Club del café'), findsOneWidget);
    repo.controllers.last.addError(StateError('nuevo error'));
    await tester.pump();
    expect(find.text('Club del café'), findsNothing);
    repo.emit(overviewFixture());
    await tester.pumpAndSettle();
    expect(find.text('Club del café'), findsOneWidget);
  });

  testWidgets('valores exactos, alcances temporales y promedio accesible', (
    tester,
  ) async {
    final repo = await _pump(tester);
    repo.emit(overviewFixture());
    await tester.pumpAndSettle();
    expect(find.text('10.00 puntos'), findsOneWidget);
    expect(
      find.textContaining(
        '3 compras evaluadas. Incluye compras de cero puntos; excluye pendientes',
      ),
      findsOneWidget,
    );
    expect(
      find.text('Saldo disponible actual: -1.23456789 puntos'),
      findsOneWidget,
    );
    expect(find.text('Pendientes de liquidación: 2 puntos'), findsOneWidget);
    expect(find.text('Puntos en revisión: 3 puntos'), findsOneWidget);
    expect(find.textContaining('01/12/2026 – 19/12/2026'), findsOneWidget);
    await _visible(tester, find.text('Ver cliente'));
    expect(find.textContaining(r'-$180143985094819.82'), findsOneWidget);
    expect(find.text('+52 (55) 0000-0103'), findsOneWidget);
    expect(find.text('Puede canjear'), findsOneWidget);
    expect(find.text('Puesto global #12'), findsOneWidget);
  });

  for (final server in [false, true]) {
    for (final received in [false, true]) {
      testWidgets('contexto local server=$server recepción=$received', (
        tester,
      ) async {
        final repo = await _pump(tester);
        repo.emit(overviewFixture(serverSync: server, received: received));
        await tester.pumpAndSettle();
        expect(
          find.text(
            server
                ? 'Datos conocidos por este dispositivo'
                : 'Datos de este dispositivo',
          ),
          findsOneWidget,
        );
        expect(
          find.text('Sin recepción registrada'),
          server && !received ? findsOneWidget : findsNothing,
        );
        expect(
          find.textContaining('Última recepción de datos:'),
          server && received ? findsOneWidget : findsNothing,
        );
        expect(
          find.text('La recepción no garantiza un saldo global actualizado.'),
          server ? findsOneWidget : findsNothing,
        );
      });
    }
  }

  testWidgets(
    'programa y meta ausentes conservan historia; vacío y búsqueda distintos',
    (tester) async {
      final repo = await _pump(tester);
      repo.emit(
        overviewFixture(
          program: false,
          evaluated: 0,
          rows: [],
          total: 0,
          registered: 0,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Programa sin configurar'), findsOneWidget);
      expect(find.text('Sin meta configurada'), findsOneWidget);
      expect(find.text('Sin compras evaluadas'), findsOneWidget);
      expect(find.text('Puntos generados: 30'), findsOneWidget);
      expect(find.text('Aún no hay clientes.'), findsOneWidget);
      repo.emit(overviewFixture(rows: [], total: 0));
      await tester.pumpAndSettle();
      expect(find.text('Sin compras válidas en el periodo.'), findsOneWidget);
      await _search(tester, '999');
      repo.emit(overviewFixture(query: repo.queries.last, rows: [], total: 0));
      await tester.pumpAndSettle();
      expect(find.text('No hay clientes que coincidan.'), findsOneWidget);
      expect(find.text('Mostrando 0–0 de 0'), findsOneWidget);
    },
  );

  testWidgets(
    'página, búsqueda global, órdenes y reinicios delegados al repositorio',
    (tester) async {
      final repo = await _pump(tester);
      repo.emit(overviewFixture());
      await tester.pumpAndSettle();
      expect(repo.queries.single.pageSize, 10);
      expect(repo.queries.single.order, LoyaltyRankOrder.purchases);
      await _tap(tester, find.byKey(const Key('loyalty_next')));
      expect(repo.queries.last.page, 1);
      repo.emit(
        overviewFixture(
          query: repo.queries.last,
          rows: [
            rankFixture(position: 11),
            rankFixture(id: 'b', position: 12),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Mostrando 11–12 de 12'), findsOneWidget);
      await _search(tester, '0103');
      expect(repo.queries.last.search, '0103');
      expect(repo.queries.last.page, 0);
      repo.emit(overviewFixture(query: repo.queries.last, total: 1));
      await tester.pumpAndSettle();
      expect(find.text('Puesto global #12'), findsOneWidget);
      expect(find.text('Mostrando 1–1 de 1'), findsOneWidget);
      expect(find.text('12'), findsOneWidget); // Indicador sin filtrar.
      await _tap(tester, find.text('Más compras'));
      await _tap(tester, find.text('Mayor importe neto').last);
      expect(repo.queries.last.order, LoyaltyRankOrder.netAmount);
      expect(repo.queries.last.search, '0103');
      repo.emit(overviewFixture(query: repo.queries.last, total: 1));
      await tester.pumpAndSettle();
      await _tap(tester, find.text('Mayor importe neto'));
      await _tap(tester, find.text('Más puntos generados').last);
      expect(repo.queries.last.order, LoyaltyRankOrder.generatedPoints);
      repo.emit(overviewFixture(query: repo.queries.last, total: 1));
      await tester.pumpAndSettle();
      expect(
        find.text('Puntos generados del periodo: 9007199254740991.12345678'),
        findsOneWidget,
      );
      await _tap(tester, find.byTooltip('Limpiar búsqueda'));
      expect(repo.queries.last.search, '');
      expect(repo.queries.last.order, LoyaltyRankOrder.generatedPoints);
    },
  );

  testWidgets(
    'página invalidada reactivamente solicita última válida y permite salir',
    (tester) async {
      final repo = await _pump(tester);
      repo.emit(overviewFixture(total: 25));
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(const Key('loyalty_next')));
      repo.emit(overviewFixture(query: repo.queries.last, total: 25));
      await tester.pumpAndSettle();
      await _tap(tester, find.byKey(const Key('loyalty_next')));
      expect(repo.queries.last.page, 2);
      repo.emit(overviewFixture(query: repo.queries.last, total: 11, rows: []));
      await tester.pump();
      expect(repo.queries.last.page, 1);
      repo.emit(overviewFixture(query: repo.queries.last, total: 0, rows: []));
      await tester.pump();
      expect(repo.queries.last.page, 0);
      repo.emit(overviewFixture(query: repo.queries.last, total: 0, rows: []));
      await tester.pumpAndSettle();
      await _search(tester, 'otra');
      expect(repo.queries.last.page, 0);
    },
  );

  testWidgets(
    'periodos S2 y cancelar fechas conserva filtro y etiqueta anterior',
    (tester) async {
      final repo = await _pump(tester);
      repo.emit(overviewFixture());
      await tester.pumpAndSettle();
      final now = DateTime(2026, 12, 19, 12);
      for (final choice in ['Hoy', 'Últimos 30 días']) {
        await _tap(tester, find.text('Este mes').last);
        await _tap(tester, find.text(choice).last);
        final period = repo.queries.last.period.resolve(now);
        expect(
          period.start,
          choice == 'Hoy' ? DateTime(2026, 12, 19) : DateTime(2026, 11, 20),
        );
        repo.emit(overviewFixture(query: repo.queries.last));
        await tester.pumpAndSettle();
        await _tap(tester, find.text(choice).last);
        await _tap(tester, find.text('Este mes').last);
        repo.emit(overviewFixture());
        await tester.pumpAndSettle();
      }
      final before = repo.queries.length;
      await _tap(tester, find.text('Este mes').last);
      await _tap(tester, find.text('Personalizado').last);
      expect(find.byType(DateRangePickerDialog), findsOneWidget);
      Navigator.of(tester.element(find.byType(DateRangePickerDialog))).pop();
      await tester.pumpAndSettle();
      expect(repo.queries.length, before);
      expect(find.text('Este mes'), findsOneWidget);
      await _tap(tester, find.text('Este mes').last);
      await _tap(tester, find.text('Personalizado').last);
      Navigator.of(tester.element(find.byType(DateRangePickerDialog))).pop(
        DateTimeRange(start: DateTime(2020, 2, 28), end: DateTime(2020, 2, 29)),
      );
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 350));
      expect(
        repo.queries.last.period.resolve(now).endExclusive,
        DateTime(2020, 3),
      );
      repo.emit(overviewFixture(query: repo.queries.last));
      await tester.pumpAndSettle();
      expect(find.textContaining('28/02/2020 – 29/02/2020'), findsOneWidget);
    },
  );

  testWidgets(
    'cambios rápidos esperan cancelación e ignoran entregas anteriores; dispose cancela',
    (tester) async {
      final repo = await _pump(tester);
      repo.emit(overviewFixture());
      await tester.pumpAndSettle();
      final gate = Completer<void>();
      repo.cancelGate = gate.future;
      await _search(tester, 'a');
      await _search(tester, 'ab');
      await _search(tester, 'abc');
      expect(repo.queries, hasLength(1));
      repo.controllers.first.add(overviewFixture(name: 'Obsoleto'));
      await tester.pump();
      expect(find.text('Obsoleto'), findsNothing);
      gate.complete();
      await tester.pump();
      expect(repo.queries, hasLength(2));
      expect(repo.queries.last.search, 'abc');
      repo.emit(overviewFixture(name: 'Vigente'));
      await tester.pumpAndSettle();
      expect(find.text('Vigente'), findsOneWidget);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pump();
      expect(repo.cancellations, 2);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('reemplazar repositorio cambia lector conservando query', (
    tester,
  ) async {
    final first = await _pump(tester);
    first.emit(overviewFixture());
    await tester.pumpAndSettle();
    await _search(tester, '0103');
    final next = LoyaltyOverviewUiFixture()..automatic = true;
    addTearDown(next.close);
    await tester.pumpWidget(
      RepaintBoundary(
        key: const Key('overview_capture'),
        child: MaterialApp(home: LoyaltyOverviewScreen(repository: next)),
      ),
    );
    await tester.pumpAndSettle();
    expect(first.cancellations, 2);
    expect(next.queries.single.search, '0103');
  });

  for (final scenario in [
    (
      name: 'desktop-light',
      size: const Size(1440, 1000),
      dark: false,
      scale: 1.0,
      server: false,
    ),
    (
      name: 'tablet-dark',
      size: const Size(800, 1100),
      dark: true,
      scale: 1.0,
      server: true,
    ),
    (
      name: 'mobile-320-light',
      size: const Size(320, 740),
      dark: false,
      scale: 1.3,
      server: false,
    ),
    (
      name: 'mobile-320-dark',
      size: const Size(320, 740),
      dark: true,
      scale: 1.0,
      server: true,
    ),
  ]) {
    testWidgets('layout, teclado, semántica y captura ${scenario.name}', (
      tester,
    ) async {
      final repo = await _pump(
        tester,
        size: scenario.size,
        dark: scenario.dark,
        scale: scenario.scale,
      );
      repo.emit(
        overviewFixture(
          serverSync: scenario.server,
          total: 1,
          totalRanked: 1,
          rows: [
            rankFixture(
              position: 1,
              name:
                  'María de los Ángeles Hernández del Valle y Fernández con nombre muy largo',
            ),
          ],
        ),
      );
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _capture(tester, '${scenario.name}-header');
      await _visible(tester, find.text('Ver cliente'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      await _capture(tester, '${scenario.name}-ranking');
      await _visible(
        tester,
        find.byKey(const Key('loyalty_search')),
        down: false,
      );
      await tester.tap(find.byKey(const Key('loyalty_search')));
      tester.view.viewInsets = const FakeViewPadding(bottom: 280);
      addTearDown(tester.view.resetViewInsets);
      await tester.pumpAndSettle();
      await tester.enterText(find.byKey(const Key('loyalty_search')), '0103');
      await tester.pump();
      repo.emit(overviewFixture(serverSync: scenario.server, total: 1));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      final handle = tester.ensureSemantics();
      await _visible(tester, find.text('Ver cliente'));
      await tester.pumpAndSettle();
      expect(
        tester.getSemantics(find.text('Ver cliente')).label,
        contains('Ver cliente'),
      );
      handle.dispose();
    });
  }
}

Future<LoyaltyOverviewUiFixture> _pump(
  WidgetTester tester, {
  Size size = const Size(900, 1800),
  bool dark = false,
  double scale = 1,
}) async {
  await tester.binding.setSurfaceSize(size);
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final repo = LoyaltyOverviewUiFixture();
  addTearDown(repo.close);
  await tester.pumpWidget(
    RepaintBoundary(
      key: const Key('overview_capture'),
      child: MaterialApp(
        debugShowCheckedModeBanner: false,
        theme: ThemeData(
          primarySwatch: Colors.blue,
          brightness: dark ? Brightness.dark : Brightness.light,
        ),
        builder: (context, child) => MediaQuery(
          data: MediaQuery.of(
            context,
          ).copyWith(textScaler: TextScaler.linear(scale)),
          child: child!,
        ),
        home: LoyaltyOverviewScreen(repository: repo),
      ),
    ),
  );
  await tester.pump();
  return repo;
}

Future<void> _visible(
  WidgetTester tester,
  Finder target, {
  bool down = true,
}) async {
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      target,
      down ? 250 : -250,
      scrollable: find.byType(Scrollable).first,
      maxScrolls: 60,
    );
  }
  await tester.ensureVisible(target);
}

Future<void> _tap(WidgetTester tester, Finder target) async {
  await _visible(tester, target);
  await tester.tap(target);
  await tester.pump();
  // Permite transiciones de rutas sin esperar un loader de duración indefinida.
  await tester.pump(const Duration(milliseconds: 350));
}

Future<void> _search(WidgetTester tester, String text) async {
  await _visible(tester, find.byKey(const Key('loyalty_search')));
  await tester.enterText(find.byKey(const Key('loyalty_search')), text);
  await tester.pump();
}

Future<void> _capture(WidgetTester tester, String name) async {
  const directory = String.fromEnvironment('S3_VISUAL_DIR');
  if (directory.isEmpty) return;
  final boundary = tester.renderObject<RenderRepaintBoundary>(
    find.byKey(const Key('overview_capture')),
  );
  await tester.runAsync(() async {
    final image = await boundary.toImage();
    try {
      final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
      await Directory(directory).create(recursive: true);
      await File(
        '$directory/$name.png',
      ).writeAsBytes(bytes.buffer.asUint8List());
    } finally {
      image.dispose();
    }
  });
}
