import 'package:drift/drift.dart' show DatabaseConnection, Value;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:pos_flutter/application/barcode_printing/barcode_print_document.dart';
import 'package:pos_flutter/application/barcode_printing/barcode_print_output.dart';
import 'package:pos_flutter/application/commands/customer_cards/assign_customer_card_command.dart';
import 'package:pos_flutter/application/customer_cards/customer_card_reprint_service.dart';
import 'package:pos_flutter/application/sync/projections/customer_card_store.dart';
import 'package:pos_flutter/application/sync/projections/customer_loyalty_store.dart';
import 'package:pos_flutter/core/di/injection.dart';
import 'package:pos_flutter/data/local/customer_cards/customer_card_pdf.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/repositories/cliente_repository_impl.dart';
import 'package:pos_flutter/data/repositories/customer_account_repository_impl.dart';
import 'package:pos_flutter/data/repositories/drift_customer_card_repository.dart';
import 'package:pos_flutter/domain/clientes/cliente.dart';
import 'package:pos_flutter/domain/customer_cards/customer_card_batch.dart';
import 'package:pos_flutter/domain/repositories/cliente_repository.dart';
import 'package:pos_flutter/domain/repositories/confirmed_sale_repository.dart';
import 'package:pos_flutter/domain/repositories/customer_card_repository.dart';
import 'package:pos_flutter/domain/ventas/confirmed_sale.dart';
import 'package:pos_flutter/presentation/pages/gestion_clientes/cliente_account_screen.dart';
import 'package:pos_flutter/presentation/pages/gestion_clientes/customer_cards/customer_assigned_cards_panel.dart';
import 'package:pos_flutter/presentation/pages/gestion_clientes/customer_cards/customer_card_preview_screen.dart';
import '../../../support/loyalty_redemption_harness.dart';
import '../../../application/customer_cards/customer_cards_test.dart'
    as fixtures;

class _Sales implements ConfirmedSaleRepository {
  @override
  Stream<List<ConfirmedSale>> watchSales() => Stream.value([]);
}

class _Output implements BarcodePrintOutput {
  final saved = <BarcodePrintDocument>[], printed = <BarcodePrintDocument>[];
  @override
  Future<bool> canPrint() async => true;
  @override
  Future<bool> save(BarcodePrintDocument document) async {
    saved.add(document);
    return false;
  }

  @override
  Future<bool> print(BarcodePrintDocument document) async {
    printed.add(document);
    return false;
  }
}

void main() {
  late LoyaltyRedemptionHarness h;
  late _Output output;
  setUp(() async {
    await getIt.reset();
    h = LoyaltyRedemptionHarness(
      database: AppDatabase.forTesting(
        DatabaseConnection(
          NativeDatabase.memory(),
          closeStreamsSynchronously: true,
        ),
      ),
    );
    await h.prepare(target: 100);
    output = _Output();
    final repository = DriftCustomerCardRepository(h.cards);
    getIt.registerSingleton<CustomerCardRepository>(repository);
    getIt.registerSingleton<CustomerCardReprintService>(
      CustomerCardReprintService(
        repository: repository,
        renderer: CustomerCardPdf(),
      ),
    );
    getIt.registerSingleton<BarcodePrintOutput>(output);
    getIt.registerSingleton<CustomerCardStore>(h.cards);
    getIt.registerSingleton<CustomerLoyaltyStore>(h.loyalty);
    getIt.registerSingleton<ClienteRepository>(
      ClienteRepositoryImpl(h.db.clienteDao),
    );
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('net.nfet.printing'), (
          call,
        ) async {
          if (call.method == 'printingInfo') {
            return {'canPrint': true, 'canRaster': false};
          }
          return null;
        });
  });
  tearDown(() async {
    await getIt.reset();
    await h.db.close();
    await h.config.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('net.nfet.printing'),
          null,
        );
  });

  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
      await tester.pump(const Duration(milliseconds: 100));
    }
    await tester.pumpAndSettle();
  }

  Future<CustomerCardBatch> assigned(int count) async {
    final batch = await fixtures.service(h).issue(fixtures.issue(count: count));
    for (final card in batch.cards) {
      await h.loyaltyCommands.assign(
        AssignCustomerCardCommand(code: card.code, clienteId: h.customerId),
      );
    }
    return batch;
  }

  Future<void> panel(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: SingleChildScrollView(
            child: CustomerAssignedCardsPanel(clienteId: h.customerId),
          ),
        ),
      ),
    );
    await settle(tester);
  }

  testWidgets(
    'ficha muestra disponibles, pendientes, avance e historial desplegable sin tarjeta',
    (tester) async {
      tester.view.physicalSize = const Size(320, 1100);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.runAsync(() async {
        await h.earn();
        await h.earn(credit: true);
      });
      await tester.pumpWidget(
        MaterialApp(
          home: ClienteAccountScreen(
            cliente: Cliente(id: h.customerId, nombre: 'Ana', telefono: null),
            repository: CustomerAccountRepositoryImpl(h.db),
            salesRepository: _Sales(),
          ),
        ),
      );
      await settle(tester);
      expect(find.text('Puntos disponibles: 4'), findsOneWidget);
      expect(find.text('Pendientes de liquidación: 4'), findsOneWidget);
      expect(find.text('Faltan 96 puntos para el beneficio.'), findsOneWidget);
      expect(find.text('Sin tarjeta asociada.'), findsOneWidget);
      expect(find.text('Reimprimir tarjeta'), findsNothing);
      expect(find.textContaining('Compra: 4 puntos'), findsNothing);
      await tester.tap(find.text('Ver movimientos'));
      await settle(tester);
      expect(find.textContaining('Compra: 4 puntos'), findsNWidgets(2));
      await tester.runAsync(() async {
        await (h.db.update(
          h.db.loyaltyMovements,
        )..where((m) => m.state.equals('credit_pending'))).write(
          const LoyaltyMovementsCompanion(state: Value('card_conflict')),
        );
      });
      await settle(tester);
      expect(find.text('Puntos en revisión: 4'), findsOneWidget);
      expect(find.text('Puntos disponibles: 4'), findsOneWidget);
      expect(find.text('Pendientes de liquidación: 4'), findsNothing);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await settle(tester);
    },
  );

  testWidgets(
    'elige una tarjeta y A4; guardar e imprimir usan solo esa tarjeta sin nuevas emisiones',
    (tester) async {
      final batch = (await tester.runAsync(() => assigned(2)))!;
      final before = (await tester.runAsync(
        () => h.db.select(h.db.events).get(),
      ))!;
      await panel(tester);
      await tester.tap(find.text('Reimprimir tarjeta'));
      await settle(tester);
      await tester.tap(find.text(batch.cards.first.code).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text(batch.cards.last.code).last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Carta').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('A4').last);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ver tarjeta'));
      await settle(tester);
      final preview = tester.widget<CustomerCardPreviewScreen>(
        find.byType(CustomerCardPreviewScreen),
      );
      expect(preview.document.codes, 1);
      expect(preview.document.pages, 1);
      expect(preview.document.paper, PdfPageFormat.a4);
      expect(preview.label, contains(batch.cards.last.code));
      await tester.tap(find.text('Guardar PDF'));
      await settle(tester);
      await tester.tap(find.text('Imprimir'));
      await settle(tester);
      expect(output.saved.single.bytes, preview.document.bytes);
      expect(output.printed.single.bytes, preview.document.bytes);
      expect(
        await tester.runAsync(() => h.db.select(h.db.events).get()),
        before,
      );
      expect(
        await tester.runAsync(
          () => h.db.select(h.db.customerCardDocuments).get(),
        ),
        isEmpty,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await settle(tester);
    },
  );

  testWidgets(
    'cancelar no exporta y un conflicto posterior deshabilita la reimpresión',
    (tester) async {
      final batch = (await tester.runAsync(() => assigned(1)))!;
      await panel(tester);
      await tester.tap(find.text('Reimprimir tarjeta'));
      await settle(tester);
      await tester.tap(find.text('Cancelar'));
      await settle(tester);
      expect(find.byType(CustomerCardPreviewScreen), findsNothing);
      expect(output.saved, isEmpty);
      expect(output.printed, isEmpty);
      await tester.runAsync(() async {
        await (h.db.update(h.db.events)
              ..where((e) => e.eventId.equals(batch.eventId)))
            .write(const EventsCompanion(deliveryStatus: Value('rejected')));
      });
      await settle(tester);
      expect(
        find.textContaining('No disponible para reimpresión'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Reimprimir tarjeta'),
            )
            .onPressed,
        isNull,
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await settle(tester);
    },
  );

  testWidgets(
    'un conflicto durante la selección impide abrir PDF y permite volver a consultar',
    (tester) async {
      final batch = (await tester.runAsync(() => assigned(1)))!;
      await panel(tester);
      await tester.tap(find.text('Reimprimir tarjeta'));
      await settle(tester);
      await tester.runAsync(() async {
        await (h.db.update(h.db.events)
              ..where((e) => e.eventId.equals(batch.eventId)))
            .write(const EventsCompanion(deliveryStatus: Value('conflict')));
      });
      await tester.tap(find.text('Ver tarjeta'));
      await settle(tester);
      expect(find.byType(CustomerCardPreviewScreen), findsNothing);
      expect(
        find.textContaining('No se pudo preparar la tarjeta:'),
        findsOneWidget,
      );
      expect(output.printed, isEmpty);
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await settle(tester);
    },
  );
}
