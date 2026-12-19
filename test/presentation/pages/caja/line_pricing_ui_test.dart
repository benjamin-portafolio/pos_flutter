import 'dart:async';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:drift/native.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/commands/ventas/actualizar_producto_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/agregar_producto_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/cambiar_precio_linea_venta_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/cambio_precio_linea_intent.dart';
import 'package:pos_flutter/application/commands/ventas/cambio_precio_linea_result.dart';
import 'package:pos_flutter/application/commands/ventas/precio_linea_venta_borrador_command_service.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/sync/payloads/sale_item_snapshot.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/repositories/producto_repository_impl.dart';
import 'package:pos_flutter/data/repositories/sale_draft_repository_impl.dart';
import 'package:pos_flutter/data/repositories/unidad_inventario_repository_impl.dart';
import 'package:pos_flutter/domain/ventas/sale_draft.dart';
import 'package:pos_flutter/presentation/pages/caja/caja_screen.dart';
import 'package:pos_flutter/presentation/pages/caja/barcode/physical_barcode_reader.dart';
import 'package:pos_flutter/presentation/pages/caja/draft_item_inline_editor.dart';
import 'package:pos_flutter/presentation/pages/caja/payment_method_screen.dart';
import 'package:pos_flutter/presentation/pages/caja/sale_line_price_dialog.dart';
import '../../../support/line_pricing_harness.dart';

class _Prices extends PrecioLineaVentaBorradorCommandService {
  _Prices(LinePricingHarness h, {bool enabled = true})
    : super(
        store: h.db.saleDao,
        events: h.events,
        context: h.context,
        availability: h.availability(enabled: enabled),
      );
  int prepared = 0;
  bool failBefore = false, failAfter = false;
  Completer<void>? block;
  Future<void> Function()? beforeApply;
  final attempts = <CambioPrecioLineaIntent>[];
  @override
  CambioPrecioLineaIntent preparar(CambiarPrecioLineaVentaBorradorCommand c) {
    prepared++;
    return super.preparar(c);
  }

  @override
  Future<CambioPrecioLineaResult> cambiarPrecioLinea(
    CambioPrecioLineaIntent i,
  ) async {
    attempts.add(i);
    await block?.future;
    await beforeApply?.call();
    if (failBefore) throw StateError('Fallo simulado antes de escribir');
    final result = await super.cambiarPrecioLinea(i);
    if (failAfter) throw StateError('Respuesta perdida simulada');
    return result;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    if (Platform.environment['POS_LINE_VISUAL_DIR'] == null) return;
    for (final e in {
      'Roboto':
          '/opt/homebrew/share/flutter/engine/src/flutter/txt/third_party/fonts/Roboto-Regular.ttf',
      'MaterialIcons':
          '/opt/homebrew/share/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    }.entries) {
      final loader = FontLoader(e.key)
        ..addFont(File(e.value).readAsBytes().then(ByteData.sublistView));
      await loader.load();
    }
  });
  for (final mode in AppMode.values) {
    group(mode.name, () {
      late LinePricingHarness h;
      late SaleDraftRepositoryImpl repo;
      late _Prices prices;
      final boundary = GlobalKey();
      setUp(() async {
        h = LinePricingHarness(mode);
        await h.catalog();
        repo = h.repository;
        prices = _Prices(h);
      });
      tearDown(() async {
        debugDefaultTargetPlatformOverride = null;
        await h.close();
      });
      Future<void> settle(WidgetTester t) async {
        for (var i = 0; i < 4; i++) {
          await t.pump(const Duration(milliseconds: 50));
          await t.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
        await t.pumpAndSettle();
        expect(t.takeException(), isNull);
      }

      void check(
        String name,
        Future<void> Function(WidgetTester) body, {
        TargetPlatform platform = TargetPlatform.linux,
      }) {
        testWidgets(name, (tester) async {
          try {
            await body(tester);
          } finally {
            await tester.pumpWidget(const SizedBox.shrink());
            await settle(tester);
          }
        }, variant: TargetPlatformVariant({platform}));
      }

      Future<void> open(
        WidgetTester t, {
        SaleItemSnapshot? snapshot,
        int? total,
        Size size = const Size(1280, 900),
        bool seed = true,
      }) async {
        t.view.physicalSize = size;
        t.view.devicePixelRatio = 1;
        addTearDown(t.view.resetPhysicalSize);
        addTearDown(t.view.resetDevicePixelRatio);
        if (seed) {
          await t.runAsync(() => h.seed(snapshot: snapshot, total: total));
        }
        await t.pumpWidget(
          RepaintBoundary(
            key: boundary,
            child: MaterialApp(
              debugShowCheckedModeBanner: false,
              theme: ThemeData(
                fontFamily: Platform.environment['POS_LINE_VISUAL_DIR'] == null
                    ? null
                    : 'Roboto',
              ),
              home: Scaffold(
                body: CajaScreen(
                  saleDraftRepository: repo,
                  ventaBorradorCommandService: h.drafts,
                  precioLineaCommandService: prices,
                  productoRepository: ProductoRepositoryImpl(
                    productoDao: h.db.productoDao,
                  ),
                  unidadInventarioRepository: UnidadInventarioRepositoryImpl(
                    unitDao: h.db.unitDao,
                  ),
                ),
              ),
            ),
          ),
        );
        await settle(t);
      }

      Future<void> price(WidgetTester t) async {
        await t.tap(find.byKey(Key('sale_line_price_${h.itemId}')));
        await settle(t);
        expect(find.byType(SaleLinePriceDialog), findsOneWidget);
      }

      Future<void> choose(
        WidgetTester t,
        String selection, [
        String? amount,
      ]) async {
        await t.tap(find.byKey(Key('line_price_$selection')));
        await settle(t);
        if (amount != null) {
          await t.enterText(find.byKey(const Key('line_price_amount')), amount);
          await settle(t);
        }
      }

      Future<SaleDraft> current(WidgetTester t) async =>
          (await t.runAsync(() => repo.watchCurrentDraft().first))!;
      Future<void> capture(WidgetTester t, String name) async {
        final dir = Platform.environment['POS_LINE_VISUAL_DIR'];
        if (dir == null) return;
        await t.pump();
        await t.runAsync(() async {
          final render =
              boundary.currentContext!.findRenderObject()!
                  as RenderRepaintBoundary;
          final image = await render.toImage();
          final bytes = (await image.toByteData(
            format: ui.ImageByteFormat.png,
          ))!;
          await Directory(dir).create(recursive: true);
          await File(
            '$dir/${mode.name}-$name.png',
          ).writeAsBytes(bytes.buffer.asUint8List());
          image.dispose();
        });
      }

      final apply = find.byKey(const Key('apply_line_price'));
      check(
        'abrir, reseleccionar, manual vigente, cancelar y Escape no escriben',
        (t) async {
          await open(t);
          final before = await t.runAsync(h.state);
          expect(
            t.getSize(find.byKey(const Key('sale_product_list'))).width,
            980,
          );
          expect(find.byType(DataTable), findsNothing);
          await capture(t, 'normal');
          await price(t);
          expect(t.widget<FilledButton>(apply).onPressed, isNull);
          await choose(t, 'normal');
          expect(t.widget<FilledButton>(apply).onPressed, isNull);
          await choose(t, 'manual');
          expect(t.widget<FilledButton>(apply).onPressed, isNull);
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await settle(t);
          expect(find.byType(SaleLinePriceDialog), findsNothing);
          await price(t);
          await t.tap(find.text('Cancelar'));
          await settle(t);
          expect(await t.runAsync(h.state), before);
          expect(prices.prepared, 0);
        },
      );
      for (final selection in ['offer', 'manual']) {
        check(
          '$selection aplica, cierra y observa resultado persistido con refs por modo',
          (t) async {
            await open(t);
            await price(t);
            await choose(t, selection, selection == 'manual' ? '92.00' : null);
            await capture(t, 'dialogo-$selection');
            await t.tap(apply);
            await settle(t);
            expect(find.byType(SaleLinePriceDialog), findsNothing);
            final sale = await current(t);
            final item = sale.items.single;
            expect(item.priceSelection, selection);
            expect(item.quantity, 2);
            expect(item.unitPriceMinor, selection == 'manual' ? 9200 : 2000);
            expect(item.standardCostMinor, 1000);
            await price(t);
            expect(t.widget<FilledButton>(apply).onPressed, isNull);
            await t.tap(find.text('Cancelar'));
            await settle(t);
            expect(prices.prepared, 1);
            final e = await t.runAsync(
              () => h.event(prices.attempts.single.command.operationId),
            );
            expect(e!.deliveryStatus, 'not_required');
            final refs = await t.runAsync(
              () => h.db.select(h.db.eventRefs).get(),
            );
            expect(refs!.length, mode == AppMode.standalone ? 0 : 2);
            if (mode == AppMode.standalone) expect(h.capabilities.reads, 0);
            if (selection == 'manual') {
              expect(find.text('Precio del vendedor'), findsOneWidget);
            }
          },
        );
      }
      for (final id in [
        'C-equal-explicit-other',
        'C-manual-to-normal-equal',
        'C-manual-to-offer-equal',
      ]) {
        check('selección con igual importe $id avanza revisión', (t) async {
          final c = linePricingCase(id);
          final before = SaleItemSnapshot.fromJson(object(c['before']));
          await open(t, snapshot: before);
          await price(t);
          final command = object(c['command']);
          await choose(t, (command['action'] as String).substring(4));
          expect(t.widget<FilledButton>(apply).onPressed, isNotNull);
          await t.tap(apply);
          await settle(t);
          final sale = await current(t);
          expect(sale.version, 8);
          expect(sale.totalMinor, before.totalMinor);
          expect(sale.items.single.manualPriceMetadata, isNull);
        });
      }
      check('oferta ausente y captura monetaria inválida bloquean aplicar', (
        t,
      ) async {
        await open(
          t,
          snapshot: SaleItemSnapshot.fromJson(
            object(linePricingCase('V3-no-offer')['input']),
          ),
        );
        await price(t);
        expect(find.text('Sin oferta configurada'), findsOneWidget);
        expect(
          t
              .widget<RadioListTile<String>>(
                find.byKey(const Key('line_price_offer')),
              )
              .enabled,
          isFalse,
        );
        await choose(t, 'manual');
        for (final value in [
          '',
          '0',
          '-1',
          '1.234',
          '90071992547409.92',
          '1,25',
          '1e2',
        ]) {
          await t.enterText(find.byKey(const Key('line_price_amount')), value);
          await settle(t);
          expect(
            t.widget<FilledButton>(apply).onPressed,
            isNull,
            reason: value,
          );
        }
        expect(prices.prepared, 0);
      });
      check(
        'retry antes y después de aplicar conserva intención completa y bloquea doble acción',
        (t) async {
          await open(t);
          await price(t);
          await choose(t, 'manual', '92');
          prices.failBefore = true;
          await t.tap(apply);
          await settle(t);
          expect(find.text('Reintentar'), findsOneWidget);
          final original = prices.attempts.single.toJson();
          prices.failBefore = false;
          prices.failAfter = true;
          await t.tap(apply);
          await settle(t);
          expect(find.byType(SaleLinePriceDialog), findsOneWidget);
          prices.failAfter = false;
          prices.block = Completer<void>();
          await t.tap(apply);
          await t.pump();
          expect(t.widget<FilledButton>(apply).onPressed, isNull);
          await t.sendKeyEvent(LogicalKeyboardKey.escape);
          await t.pump();
          expect(find.byType(SaleLinePriceDialog), findsOneWidget);
          prices.block!.complete();
          await settle(t);
          expect(find.byType(SaleLinePriceDialog), findsNothing);
          expect(prices.prepared, 1);
          expect(
            prices.attempts.map((i) => i.toJson()),
            everyElement(original),
          );
          expect((await current(t)).version, 8);
        },
      );
      check('retry no aplicado no escribe al cambiar de pestaña', (t) async {
        await open(t);
        final before = await t.runAsync(h.state);
        await price(t);
        await choose(t, 'manual', '92');
        prices.failBefore = true;
        await t.tap(apply);
        await settle(t);
        expect(find.text('Reintentar'), findsOneWidget);
        prices.failBefore = false;
        repo.selectDraft(pricingId(901));
        await settle(t);
        expect(t.widget<FilledButton>(apply).onPressed, isNull);
        expect(await t.runAsync(h.state), before);
        expect(prices.attempts.length, 1);
      });
      check(
        'cambio externo de cantidad o pestaña exige revisar base original',
        (t) async {
          await open(t);
          await price(t);
          await choose(t, 'manual', '92');
          await t.runAsync(
            () => h.drafts.actualizarProducto(
              ActualizarProductoBorradorCommand(
                saleItemId: h.itemId,
                quantity: 3,
              ),
            ),
          );
          await settle(t);
          expect(find.byKey(const Key('line_price_stale')), findsOneWidget);
          expect(t.widget<FilledButton>(apply).onPressed, isNull);
          await t.tap(find.text('Cancelar'));
          await settle(t);
          await price(t);
          await choose(t, 'manual', '92');
          repo.selectDraft(pricingId(900));
          await settle(t);
          expect(find.byKey(const Key('line_price_stale')), findsOneWidget);
          expect(prices.prepared, 0);
          await t.tap(find.text('Cancelar'));
          await settle(t);
          repo.selectDraft(h.saleId);
          await settle(t);
          expect((await current(t)).items.single.quantity, 3);
        },
      );
      check(
        'cantidad pendiente se resuelve antes de precio y mantiene selección en cantidad',
        (t) async {
          await open(t);
          await t.tap(find.byTooltip('Editar artículo'));
          await settle(t);
          await t.enterText(
            find.byKey(const Key('draft_item_quantity_field')),
            '3',
          );
          await t.tap(find.byKey(Key('sale_line_price_${h.itemId}')));
          await settle(t);
          expect(find.byType(SaleLinePriceDialog), findsNothing);
          expect(find.byType(DraftItemInlineEditor), findsOneWidget);
          expect(
            t
                .widget<TextField>(
                  find.byKey(const Key('draft_item_quantity_field')),
                )
                .controller!
                .text,
            '3',
          );
          await capture(t, 'cantidad');
          await t.tap(find.text('Listo'));
          await settle(t);
          await price(t);
          await choose(t, 'manual', '92');
          await t.tap(apply);
          await settle(t);
          await t.tap(find.byTooltip('Aumentar cantidad'));
          await settle(t);
          expect((await current(t)).items.single.quantity, 4);
          expect((await current(t)).items.single.priceSelection, 'manual');
        },
      );
      check('tarifa confirma ambas direcciones y conserva excepciones', (
        t,
      ) async {
        await open(t, total: 6000);
        await price(t);
        await choose(t, 'manual', '92');
        await t.tap(apply);
        await settle(t);
        final metadata = (await current(
          t,
        )).items.firstWhere((i) => i.id == h.itemId).manualPriceMetadata;
        await t.runAsync(
          () => h.drafts.agregar(
            AgregarProductoBorradorCommand(variantId: h.variantId),
          ),
        );
        await settle(t);
        await t.tap(find.byKey(const Key('sale_offer_toggle')));
        await settle(t);
        expect(
          find.text('1 excepción conserva su precio individual.'),
          findsOneWidget,
        );
        expect(find.text('1 línea cambia de importe.'), findsOneWidget);
        expect(
          find.text('1 línea sin oferta conserva precio normal.'),
          findsOneWidget,
        );
        await capture(t, 'tarifa-excepciones');
        await t.tap(find.text('Cancelar'));
        await settle(t);
        expect((await current(t)).pricingMode, 'normal');
        for (final target in ['offer', 'normal']) {
          await t.tap(find.byKey(const Key('sale_offer_toggle')));
          await settle(t);
          await t.tap(find.byKey(const Key('confirm_sale_pricing')));
          await settle(t);
          final sale = await current(t);
          expect(sale.pricingMode, target);
          expect(
            sale.items.firstWhere((i) => i.id == h.itemId).manualPriceMetadata,
            metadata,
          );
          expect(
            sale.items.firstWhere((i) => i.id == h.itemId).unitPriceMinor,
            9200,
          );
        }
      });
      check('medidos conserva 700 g y diferencia precio por kg del importe', (
        t,
      ) async {
        await open(
          t,
          snapshot: SaleItemSnapshot.fromJson({
            ...object(linePricingCase('V3-measured')['input']),
            'price_selection': 'inherit',
            'effective_price_source': 'normal',
            'unit_price_minor': 2500,
            'manual_price_metadata': null,
          }),
        );
        await price(t);
        await choose(t, 'manual', '90');
        expect(find.textContaining('kg'), findsWidgets);
        expect(find.text(r'Importe después: $63.00'), findsOneWidget);
        await capture(t, 'dialogo-medido');
        await t.tap(apply);
        await settle(t);
        final line = (await current(t)).items.single;
        expect(line.measuredQuantityAtomic, 700);
        expect(line.totalMinor, 6300);
      });
      check('gate cerrado explica indisponibilidad y no prepara ni escribe', (
        t,
      ) async {
        prices = _Prices(h, enabled: false);
        await open(t);
        final before = await t.runAsync(h.state);
        await t.tap(find.byKey(Key('sale_line_price_${h.itemId}')));
        await settle(t);
        expect(find.byType(SaleLinePriceDialog), findsNothing);
        expect(
          find.text('La edición individual de precios no está habilitada.'),
          findsOneWidget,
        );
        expect(prices.prepared, 0);
        expect(await t.runAsync(h.state), before);
      });
      check('cobro abierto invalida recibido y cambio cuando cambia precio', (
        t,
      ) async {
        await open(t);
        final sale = await current(t);
        final nav = Navigator.of(t.element(find.byType(CajaScreen)));
        unawaited(
          nav.push(
            MaterialPageRoute<void>(
              builder: (_) => PaymentMethodScreen(
                totalMinor: sale.totalMinor,
                saleId: sale.id,
                draft: sale,
                expectedDraftEventId: sale.lastEventId,
                expectedVersion: sale.version,
                saleDraftRepository: repo,
              ),
            ),
          ),
        );
        await settle(t);
        final text = find.byType(TextField).first;
        await t.enterText(text, '100');
        await settle(t);
        final intent = prices.preparar(
          CambiarPrecioLineaVentaBorradorCommand(
            operationId: pricingId(999),
            saleId: sale.id,
            saleItemId: sale.items.single.id,
            expectedVersion: sale.version,
            expectedDraftEventId: sale.lastEventId!,
            expectedTotalMinor: sale.totalMinor,
            expectedPriceSelection: 'inherit',
            action: 'set_manual',
            unitPriceMinor: 9200,
          ),
        );
        await t.runAsync(() => prices.cambiarPrecioLinea(intent));
        await settle(t);
        expect(find.byKey(const Key('payment_stale')), findsOneWidget);
        expect(find.text('Total pendiente de revisión'), findsOneWidget);
        expect(find.byType(TextField), findsNothing);
      });
      check('cobro se invalida al cambiar solo selección con igual total', (
        t,
      ) async {
        await open(
          t,
          snapshot: SaleItemSnapshot.fromJson(
            object(linePricingCase('C-equal-explicit-other')['before']),
          ),
        );
        final sale = await current(t);
        unawaited(
          Navigator.of(t.element(find.byType(CajaScreen))).push(
            MaterialPageRoute<void>(
              builder: (_) => PaymentMethodScreen(
                saleId: sale.id,
                totalMinor: sale.totalMinor,
                draft: sale,
                expectedVersion: sale.version,
                expectedDraftEventId: sale.lastEventId,
                saleDraftRepository: repo,
              ),
            ),
          ),
        );
        await settle(t);
        await t.tap(find.byKey(const Key('payment_tab_transfer')));
        await settle(t);
        final intent = prices.preparar(
          CambiarPrecioLineaVentaBorradorCommand(
            operationId: pricingId(998),
            saleId: sale.id,
            saleItemId: h.itemId,
            expectedVersion: sale.version,
            expectedDraftEventId: sale.lastEventId!,
            expectedTotalMinor: sale.totalMinor,
            expectedPriceSelection: 'inherit',
            action: 'set_offer',
          ),
        );
        await t.runAsync(() => prices.cambiarPrecioLinea(intent));
        await settle(t);
        expect((await current(t)).totalMinor, sale.totalMinor);
        expect(find.byKey(const Key('payment_stale')), findsOneWidget);
        expect(find.text('Total pendiente de revisión'), findsOneWidget);
      });
      check('ventana estrecha y teclado conservan lista y diálogo', (t) async {
        await open(t, size: const Size(700, 900));
        expect(find.byKey(const Key('sale_product_list')), findsOneWidget);
        final button = find.byKey(Key('sale_line_price_${h.itemId}'));
        Focus.of(
          t.element(
            find.descendant(of: button, matching: find.byType(Text)).first,
          ),
        );
        await t.tap(button);
        await settle(t);
        await choose(t, 'manual', '92');
        await capture(t, 'estrecha');
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(t);
        expect(find.byType(SaleLinePriceDialog), findsNothing);
        expect(t.takeException(), isNull);
      });
      check('precio accesible por teclado recupera foco al cancelar', (
        t,
      ) async {
        await open(t);
        final button = find.byKey(Key('sale_line_price_${h.itemId}'));
        final focus = Focus.of(
          t.element(
            find.descendant(of: button, matching: find.byType(Text)).first,
          ),
        );
        focus.requestFocus();
        await t.pump();
        await t.sendKeyEvent(LogicalKeyboardKey.enter);
        await settle(t);
        expect(find.byType(SaleLinePriceDialog), findsOneWidget);
        expect(
          await t
              .state<CajaScreenState>(find.byType(CajaScreen))
              .prepareToLeave(),
          isFalse,
        );
        expect(
          t
              .widget<OutlinedButton>(
                find.byKey(const Key('sale_offer_toggle')),
              )
              .onPressed,
          isNull,
        );
        await t.sendKeyEvent(LogicalKeyboardKey.escape);
        await settle(t);
        expect(focus.hasFocus, isTrue);
      });
      check(
        'carrera al aplicar informa base obsoleta sin cerrar ni anunciar éxito',
        (t) async {
          await open(t);
          await price(t);
          await choose(t, 'manual', '92');
          prices.beforeApply = () => h.drafts.actualizarProducto(
            ActualizarProductoBorradorCommand(
              saleItemId: h.itemId,
              quantity: 3,
            ),
          );
          await t.tap(apply);
          await settle(t);
          expect(find.byType(SaleLinePriceDialog), findsOneWidget);
          expect(find.byKey(const Key('line_price_error')), findsOneWidget);
          expect(t.widget<FilledButton>(apply).onPressed, isNull);
          final sale = await current(t);
          expect(sale.items.single.priceSelection, 'inherit');
          expect(sale.items.single.quantity, 3);
        },
      );
      check(
        'HID simulado drena antes de precio, pausa admisión y recupera foco',
        (t) async {
          await t.runAsync(
            () => h.db.productoDao.actualizarVariante(
              h.variantId,
              const ProductVariantsCompanion(
                barcode: Value('001'),
                barcodeSource: Value('unknown'),
              ),
            ),
          );
          final key = await t.runAsync(
            () => h.products.consumptionConfigurationKey(h.variantId),
          );
          final snapshot = SaleItemSnapshot.fromJson({
            ...object(linePricingCase('V2-normal')['input']),
            'consumption_configuration_key': key,
          });
          await open(t, snapshot: snapshot);
          final field = find.byKey(const Key('physical_barcode_input'));
          expect(t.widget<TextField>(field).focusNode!.hasFocus, isTrue);
          t.widget<TextField>(field).controller!.text = '001';
          await t.sendKeyEvent(LogicalKeyboardKey.enter);
          await t.testTextInput.receiveAction(TextInputAction.done);
          // Precio entra por la misma barrera que las demás acciones de Caja.
          await t.tap(find.byKey(Key('sale_line_price_${h.itemId}')));
          await settle(t);
          expect(find.byType(SaleLinePriceDialog), findsOneWidget);
          expect(
            t
                .widget<PhysicalBarcodeReader>(
                  find.byType(PhysicalBarcodeReader),
                )
                .interactionEnabled,
            isFalse,
          );
          final sale = await current(t);
          expect(sale.items.single.quantity, 3);
          expect(find.text('Cantidad conservada: 3'), findsOneWidget);
          await t.tap(find.text('Cancelar'));
          await settle(t);
          expect(t.widget<TextField>(field).focusNode!.hasFocus, isTrue);
          expect((await current(t)).items.single.priceSelection, 'inherit');
        },
        platform: TargetPlatform.windows,
      );
      check(
        'reinicio SQLite conserva selección y modal preselecciona precio persistido',
        (t) async {
          final dir = (await t.runAsync(
            () => Directory.systemTemp.createTemp('s4-line-price'),
          ))!;
          final file = File('${dir.path}/isolated.sqlite');
          await t.runAsync(h.close);
          h = LinePricingHarness(
            mode,
            database: AppDatabase.forTesting(NativeDatabase(file)),
          );
          await t.runAsync(h.catalog);
          repo = h.repository;
          prices = _Prices(h);
          await open(t);
          await price(t);
          await choose(t, 'manual', '92');
          await t.tap(apply);
          await settle(t);
          final metadata = (await current(t)).items.single.manualPriceMetadata;
          await t.pumpWidget(const SizedBox());
          await settle(t);
          await t.runAsync(h.close);
          h = LinePricingHarness(
            mode,
            database: AppDatabase.forTesting(NativeDatabase(file)),
          );
          repo = h.repository;
          prices = _Prices(h);
          h.capabilities.values[h.endpoint.baseUrl] = [
            'offer_pricing_v2',
            'line_pricing_v1',
          ];
          await open(t, seed: false);
          await price(t);
          expect(
            t
                .widget<RadioGroup<String>>(find.byType(RadioGroup<String>))
                .groupValue,
            'manual',
          );
          expect((await current(t)).items.single.manualPriceMetadata, metadata);
          expect(t.widget<FilledButton>(apply).onPressed, isNull);
          await t.pumpWidget(const SizedBox());
          await settle(t);
          addTearDown(() async {
            if (await dir.exists()) await dir.delete(recursive: true);
          });
        },
      );
    });
  }
}
