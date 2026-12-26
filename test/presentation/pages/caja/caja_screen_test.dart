import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/commands/customer_cards/customer_loyalty_command_service.dart';
import 'package:pos_flutter/application/commands/customer_cards/select_sale_customer_command.dart';
import 'package:pos_flutter/application/commands/ventas/actualizar_producto_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/eliminar_producto_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/limpiar_venta_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/venta_borrador_command_service.dart';
import 'package:pos_flutter/application/sync/projections/customer_card_store.dart';
import 'package:pos_flutter/application/sync/projections/customer_loyalty_store.dart';
import 'package:pos_flutter/application/sync/projections/loyalty_program_projection.dart';
import 'package:pos_flutter/core/di/injection.dart';
import 'package:pos_flutter/domain/clientes/cliente.dart';
import 'package:pos_flutter/domain/customer_cards/loyalty_balance.dart';
import 'package:pos_flutter/domain/customer_cards/loyalty_calculator.dart';
import 'package:pos_flutter/domain/customer_cards/loyalty_program.dart';
import 'package:pos_flutter/domain/repositories/cliente_repository.dart';
import 'package:pos_flutter/domain/ventas/sale_draft.dart';
import 'package:pos_flutter/domain/ventas/sale_draft_item.dart';
import 'package:pos_flutter/presentation/pages/caja/caja_screen.dart';
import 'package:pos_flutter/presentation/pages/caja/draft_item_inline_editor.dart';
import 'package:pos_flutter/presentation/pages/caja/models/sale_draft_display.dart';
import 'package:pos_flutter/presentation/pages/caja/payment_method_screen.dart';
import 'package:pos_flutter/presentation/pages/gestion_clientes/customer_cards/customer_loyalty_panel.dart';

import '../../../support/fake_sale_draft_repository.dart';
import '../../../support/fake_producto_repository.dart';
import '../../../support/fake_unidad_inventario_repository.dart';
import '../../../support/sale_draft_fixtures.dart';

void main() {
  for (final layout in [
    (TargetPlatform.windows, 1280.0, true),
    (TargetPlatform.macOS, 1280.0, true),
    (TargetPlatform.linux, 1280.0, true),
    (TargetPlatform.windows, 700.0, false),
    (TargetPlatform.android, 1100.0, false),
    (TargetPlatform.iOS, 360.0, false),
  ]) {
    testWidgets(
      'cliente en ${layout.$1.name} a ${layout.$2} conserva tamaño del total y ubicación adaptativa',
      (tester) async {
        _phone(tester, width: layout.$2);
        _registerCustomer();
        final updates = StreamController<SaleDraft?>.broadcast();
        addTearDown(updates.close);
        final sale = _longSale();
        await _pump(
          tester,
          sale,
          source: () async* {
            yield sale;
            yield* updates.stream;
          },
        );
        final amount = find.byKey(const Key('sale_total_amount'));
        final totalBefore = tester.getRect(amount);
        final fontBefore = tester.widget<Text>(amount).style!.fontSize;
        expect(find.byTooltip('Quitar cliente de esta venta'), findsNothing);
        updates.add(
          SaleDraft(
            id: sale.id,
            clienteId: 'customer',
            totalMinor: sale.totalMinor,
            items: sale.items,
          ),
        );
        await tester.pumpAndSettle();

        final panel = find.byType(CustomerLoyaltyPanel);
        final list = find.byKey(const Key('sale_product_list'));
        expect(panel, findsOneWidget);
        expect(find.text('Cliente: María López'), findsOneWidget);
        expect(find.text('Puntos disponibles: 120'), findsOneWidget);
        final remove = find.byTooltip('Quitar cliente de esta venta');
        final title = find.text('TOTAL DE LA VENTA');
        expect(remove.hitTestable(), findsOneWidget);
        expect(
          tester.getRect(remove).left,
          greaterThanOrEqualTo(tester.getRect(title).right),
        );
        expect(tester.getRect(amount), totalBefore);
        expect(tester.widget<Text>(amount).style!.fontSize, fontBefore);
        if (layout.$3) {
          expect(tester.getRect(panel).top, greaterThan(totalBefore.bottom));
          expect(
            tester.getRect(panel).left,
            greaterThanOrEqualTo(tester.getRect(list).right),
          );
          final customerBefore = tester.getRect(panel);
          await tester.drag(list, const Offset(0, -700));
          await tester.pumpAndSettle();
          expect(tester.getRect(panel), customerBefore);
        } else {
          expect(find.descendant(of: list, matching: panel), findsOneWidget);
        }
        expect(amount.hitTestable(), findsOneWidget);
        expect(find.text(r'Cobrar: $240.00').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant({layout.$1}),
    );
  }

  testWidgets(
    'cliente en venta sin productos conserva la X junto al título con poca altura',
    (tester) async {
      _phone(tester, width: 320);
      tester.view.physicalSize = const Size(320, 350);
      _registerCustomer();
      await _pump(
        tester,
        SaleDraft(
          id: 'sale',
          clienteId: 'customer',
          totalMinor: 0,
          items: const [],
        ),
        textScale: 1.3,
      );
      expect(find.text('TOTAL DE LA VENTA').hitTestable(), findsOneWidget);
      expect(
        find.byTooltip('Quitar cliente de esta venta').hitTestable(),
        findsOneWidget,
      );
      expect(
        find.byKey(const Key('sale_total_amount')).hitTestable(),
        findsOneWidget,
      );
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'quitar cliente bloquea doble toque y permite reintentar un fallo sin limpiar la venta',
    (tester) async {
      _phone(tester);
      _registerCustomer();
      final gate = Completer<void>();
      final commands = _CustomerSelectionCommands()
        ..gate = gate.future
        ..fail = true;
      getIt.registerSingleton<CustomerLoyaltyCommandService>(commands);
      final original = sampleSale();
      final sale = SaleDraft(
        id: original.id,
        lastEventId: 'shown-event',
        clienteId: 'customer',
        totalMinor: original.totalMinor,
        items: original.items,
      );
      await _pump(tester, sale);
      final remove = find.byKey(const Key('sale_remove_customer'));
      await tester.tap(remove);
      await tester.pump();
      expect(tester.widget<IconButton>(remove).onPressed, isNull);
      await tester.tap(remove);
      expect(commands.selections, hasLength(1));
      final command = commands.selections.single;
      expect(command.saleId, sale.id);
      expect(command.expectedEventId, sale.lastEventId);
      expect(command.clienteId, isNull);
      expect(command.cardId, isNull);
      expect(command.assignmentEventId, isNull);

      gate.complete();
      await tester.pumpAndSettle();
      expect(
        find.textContaining('No se pudo quitar el cliente.'),
        findsOneWidget,
      );
      expect(find.text('Cliente: María López'), findsOneWidget);
      expect(find.text(r'Cobrar: $109.00'), findsOneWidget);
      expect(tester.widget<IconButton>(remove).onPressed, isNotNull);
      commands.fail = false;
      await tester.tap(remove);
      await tester.pumpAndSettle();
      expect(commands.selections, hasLength(2));
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({TargetPlatform.iOS}),
  );

  testWidgets(
    'lateral de poca altura desplaza cliente y acciones sin reducir ni mover el total',
    (tester) async {
      _phone(tester, width: 1280);
      tester.view.physicalSize = const Size(1280, 400);
      _registerCustomer();
      final sale = _longSale();
      await _pump(
        tester,
        SaleDraft(
          id: sale.id,
          clienteId: 'customer',
          totalMinor: sale.totalMinor,
          items: sale.items,
        ),
      );
      final amount = find.byKey(const Key('sale_total_amount'));
      final before = tester.getRect(amount);
      expect(tester.widget<Text>(amount).style!.fontSize, 48);
      final scroll = find.ancestor(
        of: find.byType(CustomerLoyaltyPanel),
        matching: find.byType(Scrollable),
      );
      expect(
        tester.state<ScrollableState>(scroll).position.maxScrollExtent,
        greaterThan(0),
      );
      await tester.scrollUntilVisible(
        find.text(r'Cobrar: $240.00'),
        100,
        scrollable: scroll,
      );
      expect(find.text(r'Cobrar: $240.00').hitTestable(), findsOneWidget);
      expect(amount.hitTestable(), findsOneWidget);
      expect(tester.getRect(amount), before);
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({TargetPlatform.windows}),
  );

  for (final layout in [
    (TargetPlatform.windows, 1280.0, true),
    (TargetPlatform.macOS, 1280.0, true),
    (TargetPlatform.linux, 1280.0, true),
    (TargetPlatform.android, 1100.0, false),
    (TargetPlatform.iOS, 360.0, false),
  ]) {
    testWidgets(
      'total y cobro permanecen visibles al desplazar muchos productos en ${layout.$1.name}',
      (tester) async {
        _phone(tester, width: layout.$2);
        await _pump(tester, _longSale());
        final amount = find.byKey(const Key('sale_total_amount'));
        final list = find.byKey(const Key('sale_product_list'));
        final charge = find.text(r'Cobrar: $240.00');
        final before = tester.getRect(amount);
        final listBounds = tester.getRect(list);
        if (layout.$3) {
          expect(before.left, greaterThanOrEqualTo(listBounds.right));
        } else {
          expect(before.top, greaterThanOrEqualTo(listBounds.bottom));
        }
        expect(amount.hitTestable(), findsOneWidget);
        expect(charge.hitTestable(), findsOneWidget);
        await tester.drag(list, const Offset(0, -700));
        await tester.pumpAndSettle();
        expect(
          tester.state<ScrollableState>(_saleScroll).position.pixels,
          greaterThan(0),
        );
        expect(tester.getRect(amount), before);
        expect(amount.hitTestable(), findsOneWidget);
        expect(charge.hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      },
      variant: TargetPlatformVariant({layout.$1}),
    );
  }

  testWidgets(
    'estrechar escritorio mueve el total al pie y conserva venta y edición',
    (tester) async {
      _phone(tester, width: 1280);
      await _pump(
        tester,
        sampleSale(),
        units: FakeUnidadInventarioRepository(),
      );
      final state = tester.state<CajaScreenState>(find.byType(CajaScreen));
      final amount = find.byKey(const Key('sale_total_amount'));
      final list = find.byKey(const Key('sale_product_list'));
      expect(
        tester.getRect(amount).left,
        greaterThanOrEqualTo(tester.getRect(list).right),
      );
      await tester.tap(find.byTooltip('Editar artículo').first);
      await tester.pumpAndSettle();
      final quantity = find.byKey(const Key('draft_item_quantity_field'));
      await tester.enterText(quantity, '8');
      tester.view.physicalSize = const Size(700, 800);
      await tester.pumpAndSettle();
      expect(
        tester.state<CajaScreenState>(find.byType(CajaScreen)),
        same(state),
      );
      expect(
        tester.getRect(amount).top,
        greaterThanOrEqualTo(tester.getRect(list).bottom),
      );
      expect(find.text(r'$109.00'), findsOneWidget);
      expect(find.text(r'Cobrar: $109.00').hitTestable(), findsOneWidget);
      expect(tester.widget<TextField>(quantity).controller!.text, '8');
      expect(tester.takeException(), isNull);
    },
    variant: TargetPlatformVariant({TargetPlatform.windows}),
  );

  testWidgets('el teclado reduce el espacio sin ocultar el total ni el cobro', (
    tester,
  ) async {
    _phone(tester);
    await _pump(tester, _longSale());
    tester.view.viewInsets = const FakeViewPadding(bottom: 440);
    addTearDown(tester.view.resetViewInsets);
    await tester.pumpAndSettle();
    expect(
      find.byKey(const Key('sale_total_amount')).hitTestable(),
      findsOneWidget,
    );
    expect(find.text(r'Cobrar: $240.00').hitTestable(), findsOneWidget);
    expect(
      tester.getSize(find.byKey(const Key('sale_product_list'))).height,
      greaterThan(0),
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets('el total fijo observa nuevos importes y la venta vacía', (
    tester,
  ) async {
    _phone(tester);
    final updates = StreamController<SaleDraft?>.broadcast();
    addTearDown(updates.close);
    await _pump(
      tester,
      sampleSale(),
      source: () async* {
        yield sampleSale();
        yield* updates.stream;
      },
    );
    final amount = find.byKey(const Key('sale_total_amount'));
    expect(tester.widget<Text>(amount).data, r'$109.00');
    updates.add(_longSale());
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(amount).data, r'$240.00');
    expect(find.text(r'Cobrar: $240.00').hitTestable(), findsOneWidget);
    updates.add(null);
    await tester.pumpAndSettle();
    expect(tester.widget<Text>(amount).data, r'$0.00');
    expect(amount.hitTestable(), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, r'Cobrar: $0.00'),
          )
          .onPressed,
      isNull,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'caja muestra líneas, cantidades e importes y deja acciones pendientes deshabilitadas',
    (tester) async {
      _phone(tester);
      await _pump(tester, sampleSale());
      expect(find.textContaining('Test Variantes'), findsNWidgets(3));
      expect(find.text('Test Variantes · Variante 2'), findsOneWidget);
      expect(
        find.descendant(
          of: find
              .ancestor(
                of: find.widgetWithText(TextButton, r'$42.00'),
                matching: find.byType(Wrap),
              )
              .first,
          matching: find.text('2 × '),
        ),
        findsOneWidget,
      );
      expect(find.widgetWithText(TextButton, r'$42.00'), findsOneWidget);
      expect(find.text(r'$84.00'), findsOneWidget);
      expect(find.text(r'$4.00'), findsOneWidget);
      expect(
        find.byWidgetPredicate(
          (w) =>
              w is Text && w.data == r'$21.00' && w.textAlign == TextAlign.end,
        ),
        findsOneWidget,
      );
      expect(find.text(r'$109.00'), findsOneWidget);
      expect(find.text('3 artículos · 5 unidades'), findsOneWidget);
      expect(find.textContaining('mesa'), findsNothing);
      for (final button in tester.widgetList<IconButton>(
        find.byWidgetPredicate(
          (widget) =>
              widget is IconButton && widget.tooltip == 'Editar artículo',
        ),
      )) {
        expect(button.onPressed, isNotNull);
      }
      expect(find.byTooltip('Editar artículo'), findsNWidgets(3));
      expect(find.text('Añadir artículo nuevo'), findsNothing);
      expect(find.text('Ventas cobradas'), findsNothing);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, r'Cobrar: $109.00'),
            )
            .onPressed,
        isNotNull,
      );
      for (final button in tester.widgetList<IconButton>(
        find.byWidgetPredicate(
          (widget) =>
              widget is IconButton &&
              widget.tooltip == 'Escanear código de barras',
        ),
      )) {
        expect(button.onPressed, isNotNull);
      }
      expect(find.byIcon(Icons.barcode_reader), findsOneWidget);
      for (final button in tester.widgetList<TextButton>(
        find.byType(TextButton),
      )) {
        final price =
            button.key is ValueKey<String> &&
            (button.key! as ValueKey<String>).value.startsWith(
              'sale_line_price_',
            );
        expect(button.onPressed, price ? isNotNull : isNull);
      }
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'cobrar abre efectivo, cambia pestañas y regresar conserva la venta',
    (tester) async {
      _phone(tester);
      final commands = _Commands();
      await _pump(tester, sampleSale(), commands: commands);
      await tester.tap(find.text(r'Cobrar: $109.00'));
      await tester.pumpAndSettle();
      expect(find.byType(PaymentMethodScreen), findsOneWidget);
      for (final label in ['Efectivo', 'Transferencia', 'Crédito', 'Tarjeta']) {
        expect(find.text(label), findsOneWidget);
      }
      expect(find.text('Seleccionar cliente'), findsOneWidget);
      expect(find.textContaining('Total a cobrar'), findsOneWidget);
      expect(find.textContaining(r'$109.00'), findsOneWidget);
      final cash = tester.widget<TextField>(
        find.byKey(const Key('cash_received_input')),
      );
      expect(cash.enabled, isTrue);
      expect(cash.focusNode!.hasFocus, isTrue);
      expect(
        tester
            .widget<IconButton>(
              find.byWidgetPredicate(
                (widget) =>
                    widget is IconButton && widget.tooltip == 'Buscar cliente',
              ),
            )
            .onPressed,
        isNotNull,
      );
      await tester.tap(find.byKey(const Key('payment_tab_transfer')));
      await tester.pumpAndSettle();
      expect(find.byType(PaymentMethodScreen), findsOneWidget);
      expect(find.text('Confirmar transferencia'), findsOneWidget);
      await tester.tap(find.byKey(const Key('payment_tab_cash')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('cash_received_input')),
        '200',
      );
      await tester.pump();
      expect(find.text(r'$91.00'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text(r'Cobrar: $109.00'), findsOneWidget);
      expect(find.text('3 artículos · 5 unidades'), findsOneWidget);
      expect(commands.cleared, isEmpty);
    },
  );

  testWidgets('no permite cobrar un borrador sin artículos', (tester) async {
    _phone(tester);
    await _pump(tester, SaleDraft(id: 'empty', totalMinor: 0, items: []));
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, r'Cobrar: $0.00'),
          )
          .onPressed,
      isNull,
    );
  });

  testWidgets(
    'limpiar envía la venta concreta, bloquea dobles toques y observa el estado vacío',
    (tester) async {
      _phone(tester);
      final updates = StreamController<SaleDraft?>.broadcast();
      addTearDown(updates.close);
      final gate = Completer<void>();
      final commands = _Commands()..gate = gate.future;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CajaScreen(
              productoRepository: FakeProductoRepository(),
              saleDraftRepository: FakeSaleDraftRepository(() async* {
                yield sampleSale();
                yield* updates.stream;
              }),
              ventaBorradorCommandService: commands,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Limpiar venta'),
        200,
        scrollable: _saleScroll,
      );
      await tester.tap(find.text('Limpiar venta'));
      await tester.pump();
      expect(commands.cleared.single.saleId, 'sale');
      final busy = find.widgetWithText(FilledButton, 'Limpiando…');
      expect(tester.widget<FilledButton>(busy).onPressed, isNull);
      updates.add(null);
      gate.complete();
      await tester.pumpAndSettle();
      expect(find.text('La venta está vacía.'), findsOneWidget);
      expect(find.text(r'Cobrar: $0.00'), findsOneWidget);
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, r'Cobrar: $0.00'),
            )
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Limpiar venta'),
            )
            .onPressed,
        isNull,
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('un fallo al limpiar conserva el detalle y permite reintentar', (
    tester,
  ) async {
    _phone(tester);
    final commands = _Commands()..fail = true;
    await _pump(tester, sampleSale(), commands: commands);
    await tester.scrollUntilVisible(
      find.text('Limpiar venta'),
      200,
      scrollable: _saleScroll,
    );
    await tester.tap(find.text('Limpiar venta'));
    await tester.pumpAndSettle();
    expect(
      find.text('No se pudo limpiar la venta. Intenta nuevamente.'),
      findsOneWidget,
    );
    expect(find.text('3 artículos · 5 unidades'), findsOneWidget);
    expect(
      tester
          .widget<FilledButton>(
            find.widgetWithText(FilledButton, 'Limpiar venta'),
          )
          .onPressed,
      isNotNull,
    );
    commands.fail = false;
    // El aviso del fallo ocupa el pie y tapa la fila de acciones.
    await tester.pump(const Duration(seconds: 4));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Limpiar venta'));
    await tester.pumpAndSettle();
    expect(commands.cleared, hasLength(2));
  });

  testWidgets(
    'el lápiz cambia de fila después de guardar la cantidad escrita',
    (tester) async {
      _phone(tester);
      final commands = _Commands();
      await _pump(
        tester,
        sampleSale(),
        commands: commands,
        units: FakeUnidadInventarioRepository(),
      );
      await tester.tap(find.byTooltip('Editar artículo').first);
      await tester.pumpAndSettle();
      expect(find.byType(DraftItemInlineEditor), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      expect(find.byTooltip('Editar artículo'), findsNWidgets(2));
      final field = tester.widget<EditableText>(find.byType(EditableText));
      expect(field.focusNode.hasFocus, isTrue);
      expect(
        field.controller.selection,
        const TextSelection(baseOffset: 0, extentOffset: 1),
      );
      await tester.enterText(
        find.byKey(const Key('draft_item_quantity_field')),
        '8',
      );
      await tester.testTextInput.receiveAction(TextInputAction.done);
      await tester.pump();
      await tester.tap(find.byTooltip('Editar artículo').first);
      await tester.pumpAndSettle();
      expect(find.byType(DraftItemInlineEditor), findsOneWidget);
      expect(find.text('8'), findsNothing);
      await tester.tap(find.byTooltip('Cerrar edición'));
      await tester.pumpAndSettle();
      expect(find.byType(DraftItemInlineEditor), findsNothing);
      expect(commands.updated.single.quantity, 8);
      expect(commands.removed, isEmpty);
    },
  );

  testWidgets(
    'presenta medidas separadas de piezas con texto ampliado en teléfono estrecho',
    (tester) async {
      _phone(tester, width: 320);
      final sale = SaleDraft(
        id: 'sale',
        totalMinor: 25900,
        items: [...sampleSale().items, measuredSaleItem],
      );
      await _pump(tester, sale, textScale: 2);
      await tester.scrollUntilVisible(
        find.widgetWithText(TextButton, r'$200.00 / 1 kg'),
        200,
        scrollable: _saleScroll,
      );
      expect(
        find.widgetWithText(TextButton, r'$200.00 / 1 kg'),
        findsOneWidget,
      );
      await tester.scrollUntilVisible(
        find.text('4 artículos · 5 unidades · 0.750 kg'),
        200,
        scrollable: _saleScroll,
      );
      expect(find.text('4 artículos · 5 unidades · 0.750 kg'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  test(
    'indicadores acumulan una variante con condiciones distintas y separan medidas',
    () {
      final sale = SaleDraft(
        id: 'sale',
        totalMinor: 51800,
        items: [
          ...sampleSale().items,
          ...sampleSale().items,
          measuredSaleItem,
          measuredSaleItem,
        ],
      );
      expect(sale.articleCount, 4);
      expect(SaleDraftDisplay.badge(sale, 'small'), '×4');
      expect(SaleDraftDisplay.badge(sale, 'measured'), '1.500 kg');
      expect(
        SaleDraftDisplay.summary(sale),
        '4 artículos · 10 unidades · 1.500 kg',
      );
    },
  );
}

Finder get _saleScroll => find.descendant(
  of: find.byType(ListView),
  matching: find.byType(Scrollable),
);

void _phone(WidgetTester tester, {double width = 360}) {
  tester.view.physicalSize = Size(width, 800);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.resetPhysicalSize);
  addTearDown(tester.view.resetDevicePixelRatio);
}

Future<void> _pump(
  WidgetTester tester,
  SaleDraft sale, {
  _Commands? commands,
  FakeUnidadInventarioRepository? units,
  double textScale = 1,
  Stream<SaleDraft?> Function()? source,
}) async {
  await tester.pumpWidget(
    MaterialApp(
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(
          context,
        ).copyWith(textScaler: TextScaler.linear(textScale)),
        child: child!,
      ),
      home: Scaffold(
        body: CajaScreen(
          productoRepository: FakeProductoRepository(),
          saleDraftRepository: FakeSaleDraftRepository(
            source ?? () => Stream.value(sale),
          ),
          ventaBorradorCommandService: commands ?? _Commands(),
          unidadInventarioRepository: units,
        ),
      ),
    ),
  );
  await tester.pumpAndSettle();
}

SaleDraft _longSale() => SaleDraft(
  id: 'sale',
  totalMinor: 24000,
  items: [
    for (var i = 0; i < 24; i++)
      SaleDraftItem(
        id: 'line-$i',
        variantId: 'variant-$i',
        productName: 'Producto $i',
        variantName: null,
        quantity: 1,
        measuredQuantityAtomic: null,
        unitPriceMinor: 1000,
        priceReferenceQuantityAtomic: null,
        unitCode: null,
        unitSymbol: null,
        unitAtomicFactor: null,
        totalMinor: 1000,
      ),
  ],
);

class _Commands implements VentaBorradorCommandService {
  final cleared = <LimpiarVentaBorradorCommand>[];
  final updated = <ActualizarProductoBorradorCommand>[];
  final removed = <EliminarProductoBorradorCommand>[];
  Future<void>? gate;
  bool fail = false;

  @override
  Future<void> limpiar(LimpiarVentaBorradorCommand command) async {
    cleared.add(command);
    if (fail) throw StateError('fallo');
    await gate;
  }

  @override
  Future<void> actualizarProducto(
    ActualizarProductoBorradorCommand command,
  ) async {
    updated.add(command);
    if (fail) throw StateError('fallo');
    await gate;
  }

  @override
  Future<void> eliminarProducto(EliminarProductoBorradorCommand command) async {
    removed.add(command);
    if (fail) throw StateError('fallo');
    await gate;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _CustomerSelectionCommands implements CustomerLoyaltyCommandService {
  final selections = <SelectSaleCustomerCommand>[];
  Future<void>? gate;
  bool fail = false;

  @override
  Future<void> select(SelectSaleCustomerCommand command) async {
    selections.add(command);
    await gate;
    if (fail) throw StateError('fallo');
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void _registerCustomer() {
  getIt.registerSingleton<ClienteRepository>(_Customers());
  getIt.registerSingleton<CustomerLoyaltyStore>(_Loyalty());
  getIt.registerSingleton<CustomerCardStore>(_Cards());
  addTearDown(getIt.reset);
}

class _Customers implements ClienteRepository {
  @override
  Stream<List<Cliente>> watchClientes() => Stream.value([
    const Cliente(id: 'customer', nombre: 'María López', telefono: null),
  ]);
}

class _Loyalty implements CustomerLoyaltyStore {
  @override
  Stream<LoyaltyBalance> watchBalance(String clienteId) => Stream.value(
    LoyaltyBalance(
      available: BigInt.from(120) * LoyaltyCalculator.atomsPerPoint,
      pending: LoyaltyCalculator.atomsPerPoint,
      blocked: LoyaltyCalculator.atomsPerPoint,
    ),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Cards implements CustomerCardStore {
  @override
  Future<LoyaltyProgramProjection?> program() async => LoyaltyProgramProjection(
    id: 'program',
    program: LoyaltyProgram(
      name: 'Lealtad',
      rateMicros: 1000000,
      targetPoints: 200,
      benefit: 'Descuento en la siguiente compra',
    ),
  );

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
