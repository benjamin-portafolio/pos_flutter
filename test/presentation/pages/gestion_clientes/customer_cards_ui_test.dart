import 'dart:io';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pos_flutter/application/barcode_printing/barcode_print_document.dart';
import 'package:pos_flutter/application/barcode_printing/barcode_print_output.dart';
import 'package:pos_flutter/data/local/customer_cards/customer_card_pdf.dart';
import 'package:pos_flutter/data/local/customer_cards/drift_customer_card_documents.dart';
import 'package:pos_flutter/presentation/pages/gestion_clientes/customer_cards/customer_card_preview_screen.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/core/di/injection.dart';
import 'package:pos_flutter/application/commands/customer_cards/customer_card_command_service.dart';
import 'package:pos_flutter/application/sync/projections/customer_card_store.dart';
import 'package:pos_flutter/application/config/app_config_controller.dart';
import 'package:pos_flutter/domain/repositories/customer_card_repository.dart';
import 'package:pos_flutter/data/repositories/drift_customer_card_repository.dart';
import 'package:pos_flutter/presentation/pages/gestion_clientes/customer_cards/loyalty_program_screen.dart';
import 'package:pos_flutter/presentation/pages/gestion_clientes/customer_cards/customer_cards_screen.dart';
import '../../../support/variant_tracking_harness.dart';
import '../../../application/customer_cards/customer_cards_test.dart'
    show service, issue;

Future<void> flush(WidgetTester tester) async {
  for (var i = 0; i < 8; i++) {
    await tester.pump(const Duration(milliseconds: 50));
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 25)),
    );
  }
  await tester.pump();
}

class _CancelOutput implements BarcodePrintOutput {
  final saved = <BarcodePrintDocument>[], printed = <BarcodePrintDocument>[];
  @override
  Future<bool> canPrint() async => true;
  @override
  Future<bool> save(BarcodePrintDocument d) async {
    saved.add(d);
    return false;
  }

  @override
  Future<bool> print(BarcodePrintDocument d) async {
    printed.add(d);
    return false;
  }
}

void main() {
  late VariantTrackingHarness h;
  setUp(() async {
    await getIt.reset();
    h = VariantTrackingHarness();
    await h.db.customSelect('SELECT 1').get();
    getIt.registerSingleton<CustomerCardStore>(h.cards);
    getIt.registerSingleton<CustomerCardCommandService>(service(h));
    getIt.registerSingleton<AppConfigController>(h.config);
    getIt.registerSingleton<CustomerCardRepository>(
      DriftCustomerCardRepository(h.cards),
    );
  });
  tearDown(() async {
    await h.db.close();
    await h.config.dispose();
    await getIt.reset();
  });
  testWidgets(
    'programa sin defaults, errores visibles, guardado y retirar configuración',
    (tester) async {
      await tester.pumpWidget(const MaterialApp(home: LoyaltyProgramScreen()));
      await flush(tester);
      expect(find.text('Sin configurar'), findsOneWidget);
      expect(
        find.textContaining('Crédito: puntos pendientes hasta liquidar'),
        findsOneWidget,
      );
      final fields = find.byType(TextField);
      for (var i = 0; i < 4; i++) {
        expect(
          tester.widget<TextField>(fields.at(i)).controller!.text,
          isEmpty,
        );
      }
      await tester.tap(find.text('Guardar configuración'));
      await flush(tester);
      expect(find.textContaining('La tasa admite'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.enterText(fields.at(0), 'Frecuentes');
      await tester.enterText(fields.at(1), '0.125');
      await tester.enterText(fields.at(2), '250');
      await tester.enterText(fields.at(3), 'Beneficio capturado');
      await tester.ensureVisible(find.text('Guardar configuración'));
      await tester.tap(find.text('Guardar configuración'));
      await flush(tester);
      final p = await tester.runAsync(() => h.cards.program());
      expect(p!.program!.rateMicros, 125000);
      expect(p.program!.targetPoints, 250);
      await tester.pump(const Duration(seconds: 5));
      await tester.pump(const Duration(milliseconds: 300));
      await tester.ensureVisible(find.text('Conservar sin configurar'));
      await tester.tap(find.text('Conservar sin configurar'));
      await flush(tester);
      expect((await tester.runAsync(() => h.cards.program()))!.program, isNull);
      await tester.pumpWidget(const SizedBox.shrink());
      await flush(tester);
    },
  );
  testWidgets(
    'tarjetas informa alcance, separa ejemplo y emisión, y valida cantidad sin cambios',
    (tester) async {
      await tester.pumpWidget(const MaterialApp(home: CustomerCardsScreen()));
      await flush(tester);
      expect(find.text('Ver diseño de ejemplo'), findsOneWidget);
      expect(find.text('Generar tarjetas nuevas'), findsOneWidget);
      expect(find.textContaining('Escanea una en Caja'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '201');
      await tester.tap(find.text('Generar tarjetas nuevas'));
      await flush(tester);
      expect(
        find.textContaining('Cantidad de tarjetas: 1–200.'),
        findsOneWidget,
      );
      expect(await tester.runAsync(() => h.storedEvents()), isEmpty);
      await tester.pumpWidget(const SizedBox.shrink());
      await flush(tester);
    },
  );
  testWidgets(
    'vista previa, guardar, compartir e imprimir usan bytes durables; cancelar conserva emisión',
    (tester) async {
      final dir = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('cards-output-'),
      ))!;
      addTearDown(() => dir.delete(recursive: true));
      final batch = (await tester.runAsync(() => service(h).issue(issue())))!;
      final stored = (await tester.runAsync(
        () => DriftCustomerCardDocuments(
          db: h.db,
          renderer: CustomerCardPdf(),
          context: h.context,
          directory: () async => dir,
        ).publish(batch, recovery: false),
      ))!;
      List<int>? shared;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('net.nfet.printing'), (
            c,
          ) async {
            if (c.method == 'printingInfo') {
              return {'canPrint': true, 'canRaster': false};
            }
            if (c.method == 'sharePdf') {
              shared = (c.arguments as Map)['doc'] as Uint8List;
              return 0;
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('net.nfet.printing'),
              null,
            ),
      );
      final doc = BarcodePrintDocument(
            bytes: stored.bytes,
            pages: 1,
            codes: 8,
            categories: const [],
            paper: PdfPageFormat.letter,
            columns: 2,
          ),
          out = _CancelOutput();
      await tester.pumpWidget(
        MaterialApp(
          home: CustomerCardPreviewScreen(
            document: doc,
            label: 'Original',
            output: out,
          ),
        ),
      );
      await flush(tester);
      await tester.tap(find.text('Guardar PDF'));
      await flush(tester);
      await tester.tap(find.text('Compartir'));
      await flush(tester);
      await tester.tap(find.text('Imprimir'));
      await flush(tester);
      expect(out.saved.single.bytes, stored.bytes);
      expect(out.printed.single.bytes, stored.bytes);
      expect(shared, stored.bytes);
      expect((await tester.runAsync(() => h.storedEvents()))!.length, 1);
      expect(
        (await tester.runAsync(
          () => h.cards.batch(batch.id),
        ))!.cards.map((c) => c.code),
        batch.cards.map((c) => c.code),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await flush(tester);
    },
  );
}
