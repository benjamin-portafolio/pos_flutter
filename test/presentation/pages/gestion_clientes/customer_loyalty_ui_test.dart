import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:flutter/foundation.dart';
import 'package:mobile_scanner/mobile_scanner.dart';
import 'package:pos_flutter/presentation/pages/caja/barcode/physical_barcode_reader.dart';
import 'package:pos_flutter/presentation/pages/caja/sale_barcode_scanner_screen.dart';
import '../../../support/fake_mobile_scanner_platform.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/core/di/injection.dart';
import 'package:pos_flutter/application/commands/clientes/cliente_command_service.dart';
import 'package:pos_flutter/application/commands/customer_cards/customer_loyalty_command_service.dart';
import 'package:pos_flutter/application/sync/projections/customer_loyalty_store.dart';
import 'package:pos_flutter/application/sync/projections/customer_card_store.dart';
import 'package:pos_flutter/application/sync/projections/cliente_projection_store.dart';
import 'package:pos_flutter/application/sync/supplier_replenishment_availability.dart';
import 'package:pos_flutter/application/sync/sync_endpoint_config.dart';
import 'package:pos_flutter/data/repositories/cliente_repository_impl.dart';
import 'package:pos_flutter/data/repositories/sale_draft_repository_impl.dart';
import 'package:pos_flutter/domain/repositories/cliente_repository.dart';
import 'package:pos_flutter/presentation/pages/caja/customer_card_scan_flow.dart';
import 'package:pos_flutter/presentation/pages/caja/barcode/sale_barcode_read_coordinator.dart';
import 'package:pos_flutter/presentation/pages/caja/barcode/sale_barcode_read_outcome.dart';
import 'package:pos_flutter/data/repositories/producto_repository_impl.dart';
import '../../../support/variant_tracking_harness.dart';
import '../../../application/customer_cards/customer_cards_test.dart' as cards;

void main() {
  late VariantTrackingHarness h;
  late SaleDraftRepositoryImpl drafts;
  late CustomerLoyaltyCommandService commands;
  setUp(() async {
    h = VariantTrackingHarness(
      database: AppDatabase.forTesting(
        DatabaseConnection(
          NativeDatabase.memory(),
          closeStreamsSynchronously: true,
        ),
      ),
    );
    drafts = SaleDraftRepositoryImpl(
      saleDao: h.db.saleDao,
      userId: h.context.userId,
      deviceId: h.context.deviceId,
    );
    final clients = ClienteCommandService(
      eventStore: h.events,
      clienteProjectionStore: h.clientes,
      commandContext: h.context,
    );
    commands = CustomerLoyaltyCommandService(
      store: h.loyalty,
      cards: h.cards,
      clientes: h.clientes,
      drafts: h.db.saleDao,
      events: h.events,
      context: h.context,
      customerCommands: clients,
      availability: SupplierReplenishmentAvailability(
        config: h.config,
        endpoint: SyncEndpointConfig(),
        store: cards.Capabilities(),
      ),
    );
    getIt.registerSingleton<CustomerLoyaltyStore>(h.loyalty);
    getIt.registerSingleton<CustomerCardStore>(h.cards);
    getIt.registerSingleton<ClienteProjectionStore>(h.clientes);
    getIt.registerSingleton<CustomerLoyaltyCommandService>(commands);
    getIt.registerSingleton<ClienteRepository>(
      ClienteRepositoryImpl(h.db.clienteDao),
    );
  });
  tearDown(() async {
    await getIt.reset();
    await h.db.close();
    await h.config.dispose();
  });
  Future<void> show(WidgetTester t, String code) async {
    await t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => TextButton(
              onPressed: () => CustomerCardScanFlow(
                repository: drafts,
              ).run(context, code, canContinue: () => true),
              child: const Text('Escanear'),
            ),
          ),
        ),
      ),
    );
    await t.tap(find.text('Escanear'));
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 100));
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    await t.pumpAndSettle();
  }

  testWidgets(
    'cancelar tarjeta disponible conserva cliente y tarjeta sin asignación',
    (t) async {
      final batch = await cards.service(h).issue(cards.issue(count: 1));
      await show(t, batch.cards.single.code);
      expect(find.text('Asociar tarjeta'), findsOneWidget);
      await t.tap(find.text('Cancelar'));
      await t.pumpAndSettle();
      expect(await h.db.select(h.db.customerCardAssignments).get(), isEmpty);
      expect(await h.db.select(h.db.clientes).get(), isEmpty);
    },
  );
  testWidgets(
    'cliente nuevo reutiliza formulario y queda seleccionado en borrador vacío',
    (t) async {
      final batch = await cards.service(h).issue(cards.issue(count: 1));
      await show(t, batch.cards.single.code);
      await t.tap(find.text('Crear cliente'));
      await t.pumpAndSettle();
      final fields = find.byType(TextFormField);
      await t.enterText(fields.at(0), 'Ana');
      await t.enterText(fields.at(1), '555');
      await t.tap(find.text('Guardar'));
      for (var i = 0; i < 8; i++) {
        await t.pump(const Duration(milliseconds: 100));
        await t.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
      }
      await t.pumpAndSettle();
      final client = (await h.db.select(h.db.clientes).get()).single;
      expect(
        (await t.runAsync(() => drafts.watchCurrentDraft().first))!.clienteId,
        client.id,
      );
      expect(
        (await h.loyalty.card(batch.cards.single.code))!.clienteId,
        client.id,
      );
      expect(t.takeException(), isNull);
    },
  );
  testWidgets('tarjeta desconocida nunca ofrece crear producto', (t) async {
    await show(t, 'TC000000000000000000000000');
    expect(find.textContaining('Tarjeta no encontrada'), findsOneWidget);
    expect(find.text('Dar de alta un producto'), findsNothing);
    expect(await h.db.select(h.db.products).get(), isEmpty);
  });
  test(
    'enrutador reservado no consulta productos ni agrega partidas',
    () async {
      final coordinator = SaleBarcodeReadCoordinator(
        products: ProductoRepositoryImpl(productoDao: h.db.productoDao),
        commands: h.drafts,
      );
      var count = 0;
      final result = await coordinator.read(
        'TC000000000000000000000001',
        canContinue: () => true,
        selectProduct: (_) => throw StateError('producto'),
        requestQuantity: (_) => throw StateError('cantidad'),
        assignUnknownCode: (_) => throw StateError('asignación de producto'),
        readCustomerCard: (_) async {
          count++;
          return true;
        },
      );
      expect(result.outcome, SaleBarcodeReadOutcome.customerSelected);
      expect(count, 1);
      expect(await h.db.select(h.db.saleItems).get(), isEmpty);
    },
  );
  Future<void> settle(WidgetTester t) async {
    for (var i = 0; i < 8; i++) {
      await t.pump(const Duration(milliseconds: 50));
      await t.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
    }
    await t.pumpAndSettle();
    expect(t.takeException(), isNull);
  }

  testWidgets(
    'HID acepta TC sin abrir búsqueda de productos y conserva la cola al cancelar',
    (t) async {
      final batch = await cards.service(h).issue(cards.issue(count: 1));
      var searches = 0;
      debugDefaultTargetPlatformOverride = TargetPlatform.windows;
      try {
        final products = ProductoRepositoryImpl(productoDao: h.db.productoDao);
        await t.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: PhysicalBarcodeReader(
                coordinator: SaleBarcodeReadCoordinator(
                  products: products,
                  commands: h.drafts,
                ),
                saleDraftRepository: drafts,
                productoRepository: products,
                assignBarcode: (_) async => throw StateError('producto'),
                onOpenSearch: (_) => searches++,
              ),
            ),
          ),
        );
        await settle(t);
        await t.enterText(
          find.byKey(const Key('physical_barcode_input')),
          batch.cards.single.code,
        );
        await t.testTextInput.receiveAction(TextInputAction.done);
        await settle(t);
        expect(searches, 0);
        expect(find.text('Asociar tarjeta'), findsOneWidget);
        await t.tap(find.text('Cancelar'));
        await settle(t);
        expect(await h.db.select(h.db.customerCardAssignments).get(), isEmpty);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
        debugDefaultTargetPlatformOverride = null;
      }
    },
  );
  testWidgets(
    'cámara pausa el alta de tarjeta y no repite el diálogo por frames duplicados',
    (t) async {
      final batch = await cards.service(h).issue(cards.issue(count: 1));
      final previous = MobileScannerPlatform.instance,
          camera = FakeMobileScannerPlatform();
      MobileScannerPlatform.instance = camera;
      MobileScannerController.resetPlatformSessionOwner();
      try {
        await t.pumpWidget(
          MaterialApp(
            home: SaleBarcodeScannerScreen(
              productoRepository: ProductoRepositoryImpl(
                productoDao: h.db.productoDao,
              ),
              saleDraftRepository: drafts,
              ventaBorradorCommandService: h.drafts,
            ),
          ),
        );
        await settle(t);
        camera.captures.add(
          BarcodeCapture(
            barcodes: [Barcode(rawValue: batch.cards.single.code)],
          ),
        );
        await settle(t);
        camera.captures.add(
          BarcodeCapture(
            barcodes: [Barcode(rawValue: batch.cards.single.code)],
          ),
        );
        await settle(t);
        expect(find.text('Asociar tarjeta'), findsOneWidget);
        expect(camera.stops, greaterThanOrEqualTo(1));
        await t.tap(find.text('Cancelar'));
        await settle(t);
        expect(await h.db.select(h.db.customerCardAssignments).get(), isEmpty);
        expect(await h.db.select(h.db.clientes).get(), isEmpty);
      } finally {
        await t.pumpWidget(const SizedBox.shrink());
        await t.pumpAndSettle();
        MobileScannerPlatform.instance = previous;
        MobileScannerController.resetPlatformSessionOwner();
        await camera.captures.close();
      }
    },
  );
}
