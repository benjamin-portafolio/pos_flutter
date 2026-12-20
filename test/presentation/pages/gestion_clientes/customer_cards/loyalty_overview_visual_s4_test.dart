import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/presentation/pages/gestion_clientes/customer_cards/loyalty_overview_screen.dart';

import '../../../../support/loyalty_overview_ui_fixture.dart';

void main() {
  setUpAll(() async {
    const fontPath = String.fromEnvironment('S4_VISUAL_FONT');
    const iconsPath = String.fromEnvironment('S4_VISUAL_ICONS');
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
  for (final scenario in [
    for (final dark in [false, true]) ...[
      (
        name: 'desktop-${dark ? "dark" : "light"}',
        size: const Size(1440, 1000),
        dark: dark,
        scale: 1.3,
        server: dark,
      ),
      (
        name: 'tablet-${dark ? "dark" : "light"}',
        size: const Size(800, 1100),
        dark: dark,
        scale: 1.3,
        server: dark,
      ),
      (
        name: '320-${dark ? "dark" : "light"}-200',
        size: const Size(320, 740),
        dark: dark,
        scale: 2.0,
        server: dark,
      ),
    ],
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
              phone:
                  '+52 (55) 0000-0103 extensión 00000000000000000000000000000001',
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
      final customerCard = find.byKey(const ValueKey('loyalty_rank_customer'));
      if (customerCard.evaluate().isNotEmpty) {
        await Scrollable.ensureVisible(
          tester.element(customerCard),
          alignment: 0,
        );
        await tester.pumpAndSettle();
        await _capture(tester, '${scenario.name}-customer');
      }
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
      expect(
        tester
            .getSemantics(find.text('Ver cliente'))
            .getSemanticsData()
            .hasAction(ui.SemanticsAction.tap),
        isTrue,
      );
      await tester.sendKeyEvent(LogicalKeyboardKey.tab);
      expect(FocusManager.instance.primaryFocus, isNotNull);
      handle.dispose();
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    });
  }
  testWidgets('S4 captura carga, error/reintento y ausencias', (tester) async {
    final repo = await _pump(
      tester,
      size: const Size(800, 1100),
      dark: true,
      scale: 1.3,
    );
    await _capture(tester, 'states-loading');
    repo.controllers.last.addError(StateError('Ensayo controlado S4'));
    await tester.pumpAndSettle();
    await _visible(tester, find.text('Reintentar'));
    await _capture(tester, 'states-error');
    await tester.tap(find.text('Reintentar'));
    await tester.pump();
    repo.emit(
      overviewFixture(
        program: false,
        evaluated: 0,
        registered: 0,
        earning: 0,
        generatedPoints: 0,
        redemptions: 0,
        redeemedPoints: 0,
        rows: [],
        total: 0,
        totalRanked: 0,
      ),
    );
    await tester.pumpAndSettle();
    await _visible(tester, find.text('Programa sin configurar'), down: false);
    await _capture(tester, 'states-no-program');
    await _visible(tester, find.text('Aún no hay clientes.'));
    await _capture(tester, 'states-no-customers');
    repo.emit(
      overviewFixture(
        registered: 12,
        earning: 0,
        evaluated: 0,
        generatedPoints: 0,
        redemptions: 0,
        redeemedPoints: 0,
        rows: [],
        total: 0,
        totalRanked: 0,
      ),
    );
    await tester.pumpAndSettle();
    await _visible(tester, find.text('Sin compras válidas en el periodo.'));
    await _capture(tester, 'states-no-purchases');
    await _visible(tester, find.byKey(const Key('loyalty_search')));
    await tester.enterText(find.byKey(const Key('loyalty_search')), 'nadie');
    await tester.pump();
    repo.emit(overviewFixture(rows: [], total: 0, totalRanked: 12));
    await tester.pumpAndSettle();
    await _visible(tester, find.text('No hay clientes que coincidan.'));
    await _capture(tester, 'states-no-match');
    expect(tester.takeException(), isNull);
    await tester.pumpWidget(const SizedBox.shrink());
    await tester.pumpAndSettle();
  });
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

Future<void> _capture(WidgetTester tester, String name) async {
  const directory = String.fromEnvironment('S4_VISUAL_DIR');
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
