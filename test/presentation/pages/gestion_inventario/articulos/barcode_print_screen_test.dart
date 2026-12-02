import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:pos_flutter/application/barcode_printing/barcode_print_catalog.dart';
import 'package:pos_flutter/application/barcode_printing/barcode_print_document.dart';
import 'package:pos_flutter/application/barcode_printing/barcode_print_entry.dart';
import 'package:pos_flutter/application/barcode_printing/barcode_print_renderer.dart';
import 'package:pos_flutter/application/barcode_printing/barcode_print_output.dart';
import 'package:pos_flutter/data/local/barcode_printing/barcode_catalog_pdf.dart';
import 'package:pos_flutter/presentation/pages/gestion_inventario/articulos/barcode_print_screen.dart';
import 'package:pos_flutter/presentation/pages/gestion_inventario/articulos/barcode_print_preview_screen.dart';

const row = BarcodePrintEntry(
  variantId: 'v',
  articleName: 'Café',
  variantName: 'Mediano',
  code: '00123',
  accredited: true,
);

class _Catalog implements BarcodePrintCatalog {
  List<BarcodePrintEntry> rows = [row];
  @override
  Future<List<BarcodePrintEntry>> read() async => rows;
}

class _Renderer implements BarcodePrintRenderer {
  final calls = <List<BarcodePrintEntry>>[];
  bool fail = true;
  @override
  Future<BarcodePrintDocument> generate(
    List<BarcodePrintEntry> entries, {
    PdfPageFormat paper = PdfPageFormat.letter,
    int columns = 2,
  }) async {
    calls.add(entries);
    if (fail) throw const FormatException('Selecciona menos columnas.');
    return BarcodeCatalogPdf().generate(
      entries,
      paper: paper,
      columns: columns,
    );
  }
}

class _Output implements BarcodePrintOutput {
  final saved = <BarcodePrintDocument>[], printed = <BarcodePrintDocument>[];
  Completer<bool>? pending;
  bool fail = false;
  @override
  Future<bool> canPrint() async => true;
  @override
  Future<bool> save(BarcodePrintDocument d) async {
    saved.add(d);
    if (fail) throw StateError('disk');
    return pending?.future ?? true;
  }

  @override
  Future<bool> print(BarcodePrintDocument d) async {
    printed.add(d);
    if (fail) throw StateError('printer');
    return pending?.future ?? false;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('net.nfet.printing'),
          (call) async => call.method == 'printingInfo'
              ? {'canPrint': false, 'canRaster': false}
              : null,
        ),
  );
  tearDown(
    () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(
          const MethodChannel('net.nfet.printing'),
          null,
        ),
  );
  testWidgets(
    'initial selection, empty selection, combined query and explicit generation error',
    (tester) async {
      final catalog = _Catalog(), renderer = _Renderer();
      await tester.pumpWidget(
        MaterialApp(
          home: BarcodePrintScreen(
            catalog: catalog,
            renderer: renderer,
            output: _Output(),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.text('1 seleccionados de 1 códigos / variantes'),
        findsOneWidget,
      );
      await tester.tap(find.text('Desmarcar todos'));
      await tester.pump();
      expect(
        tester
            .widget<FilledButton>(
              find.widgetWithText(FilledButton, 'Vista previa del PDF'),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.text('Seleccionar todos'));
      await tester.pump();
      await tester.tap(find.text('Vista previa del PDF'));
      await tester.pumpAndSettle();
      expect(renderer.calls.single.single.code, '00123');
      expect(find.text('Selecciona menos columnas.'), findsOneWidget);
      await tester.enterText(find.byType(TextField), 'inexistente');
      await tester.pump();
      expect(
        find.text('No hay códigos generados con estos filtros.'),
        findsOneWidget,
      );
      await tester.enterText(find.byType(TextField), '00123');
      await tester.pump();
      expect(
        find.text('1 seleccionados de 1 códigos / variantes'),
        findsOneWidget,
      );
    },
  );
  testWidgets('rechecks current assignments before generating', (tester) async {
    final catalog = _Catalog(), renderer = _Renderer();
    await tester.pumpWidget(
      MaterialApp(
        home: BarcodePrintScreen(
          catalog: catalog,
          renderer: renderer,
          output: _Output(),
        ),
      ),
    );
    await tester.pumpAndSettle();
    catalog.rows = [];
    await tester.tap(find.text('Vista previa del PDF'));
    await tester.pumpAndSettle();
    expect(renderer.calls, isEmpty);
    expect(
      find.text('El catálogo cambió. Revisa la selección y vuelve a generar.'),
      findsOneWidget,
    );
    expect(
      find.text('No hay códigos generados con estos filtros.'),
      findsOneWidget,
    );
  });
  testWidgets(
    'frozen preview bytes used for save/print, duplicate exclusion, errors and normal cancellation',
    (tester) async {
      final document = (await tester.runAsync(
        () => BarcodeCatalogPdf().generate([row]),
      ))!;
      final output = _Output();
      await tester.pumpWidget(
        MaterialApp(
          home: BarcodePrintPreviewScreen(document: document, output: output),
        ),
      );
      await tester.pumpAndSettle();
      expect(
        find.textContaining(
          '1 códigos / variantes · 1 páginas · Carta · 2 columnas',
        ),
        findsOneWidget,
      );
      output.pending = Completer<bool>();
      await tester.tap(find.text('Guardar PDF'));
      await tester.pump();
      await tester.tap(find.text('Guardar PDF'));
      await tester.tap(find.text('Imprimir'));
      await tester.pump();
      expect(output.saved.length, 1);
      expect(output.printed, isEmpty);
      expect(identical(output.saved.single, document), isTrue);
      output.pending!.complete(false);
      output.pending = null;
      await tester.pumpAndSettle();
      await tester.tap(find.text('Imprimir'));
      await tester.pumpAndSettle();
      expect(identical(output.printed.single, document), isTrue);
      expect(find.textContaining('No se pudo imprimir'), findsNothing);
      output.fail = true;
      await tester.tap(find.text('Guardar PDF'));
      await tester.pumpAndSettle();
      expect(
        find.text('No se pudo guardar el PDF. Inténtalo de nuevo.'),
        findsOneWidget,
      );
      await tester.pump(const Duration(seconds: 5));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Imprimir'));
      await tester.pumpAndSettle();
      expect(
        find.text('No se pudo imprimir el PDF. Inténtalo de nuevo.'),
        findsOneWidget,
      );
    },
  );
}
