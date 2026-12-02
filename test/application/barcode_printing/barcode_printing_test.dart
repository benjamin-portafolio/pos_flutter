import 'package:pos_flutter/domain/articulos/barcode_source.dart';
import 'dart:convert';
import 'package:barcode/barcode.dart';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:pos_flutter/application/barcode_printing/barcode_print_entry.dart';
import 'package:pos_flutter/application/barcode_printing/barcode_print_filter.dart';
import 'package:pos_flutter/application/barcode_printing/barcode_print_selection.dart';
import 'package:pos_flutter/data/local/barcode_printing/barcode_catalog_pdf.dart';

BarcodePrintEntry entry(
  String id, {
  String? code,
  String? category = 'drinks',
  String categoryName = 'Bebidas',
  int? date,
  bool accredited = true,
  String? name,
}) => BarcodePrintEntry(
  variantId: id,
  articleName: name ?? 'Artículo $id',
  variantName: 'Variante $id',
  code: code ?? id.padLeft(12, '0'),
  categoryId: category,
  categoryName: category == null ? null : categoryName,
  accredited: accredited,
  generatedAtMs: date,
);
void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final day = DateTime(2026, 12, 1);
  final noon = DateTime(2026, 12, 1, 12);
  test('intersection, category union, unknown date and reset selection', () {
    final m = BarcodePrintSelection([
      entry('1', date: noon.toUtc().millisecondsSinceEpoch),
      entry('2', category: 'food', date: noon.toUtc().millisecondsSinceEpoch),
      entry('3', category: null),
      entry(
        '4',
        date: DateTime(2026, 11, 30, 23, 59).toUtc().millisecondsSinceEpoch,
      ),
      entry('5', accredited: false),
    ], now: () => noon);
    expect(m.selection.length, 4);
    m.clear();
    expect(m.selection, isEmpty);
    m.apply(
      const BarcodePrintFilter(
        date: BarcodePrintDate.today,
        categories: {'drinks'},
      ),
    );
    expect(m.selection.map((e) => e.variantId), ['1']);
    m.apply(const BarcodePrintFilter(categories: {'drinks', 'food'}));
    expect(m.selection.map((e) => e.variantId), ['1', '2', '4']);
    m.selected.remove('2');
    expect(m.selection.length, 2);
    m.apply(const BarcodePrintFilter(query: 'VARIANTE 2'));
    expect(m.selection.single.variantId, '2');
    m.apply(const BarcodePrintFilter(categories: {null}));
    expect(m.selection.single.variantId, '3');
    m.apply(
      BarcodePrintFilter(date: BarcodePrintDate.range, start: day, end: day),
    );
    expect(m.selection.map((e) => e.variantId), ['1', '2']);
  });
  test('local calendar inclusive bounds, unknown excluded', () {
    final lower = DateTime(2026, 12, 1).toUtc().millisecondsSinceEpoch;
    final upper = DateTime(2026, 12, 2).toUtc().millisecondsSinceEpoch;
    final filter = BarcodePrintFilter(
      date: BarcodePrintDate.range,
      start: day,
      end: day,
    );
    for (final date in [lower, upper - 1]) {
      expect(filter.matches(entry('1', date: date), noon), isTrue);
    }
    for (final date in [lower - 1, upper, null]) {
      expect(filter.matches(entry('1', date: date), noon), isFalse);
    }
  });
  test(
    'ambiguity is global before category/date/search/provenance filters',
    () {
      final m = BarcodePrintSelection([
        entry('1', code: '00123', date: noon.toUtc().millisecondsSinceEpoch),
        entry('2', code: '00123', category: 'other', accredited: false),
        entry('3'),
      ], now: () => noon);
      m.apply(
        const BarcodePrintFilter(
          categories: {'drinks'},
          query: 'Variante 1',
          date: BarcodePrintDate.today,
        ),
      );
      expect(m.results, isEmpty);
      expect(m.ambiguous['00123']!.length, 2);
    },
  );
  test(
    'DST calendar days use consecutive midnights, not 24-hour additions',
    () {
      for (final day in [DateTime(2026, 3, 8), DateTime(2026, 11, 1)]) {
        final next = DateTime(day.year, day.month, day.day + 1);
        if (Platform.environment['TZ'] == 'America/New_York') {
          expect(
            next.toUtc().difference(day.toUtc()).inHours,
            day.month == 3 ? 23 : 25,
          );
        }
        final f = BarcodePrintFilter(date: BarcodePrintDate.today);
        expect(
          f.matches(
            entry('1', date: next.toUtc().millisecondsSinceEpoch - 1),
            day,
          ),
          isTrue,
        );
        expect(
          f.matches(entry('1', date: next.toUtc().millisecondsSinceEpoch), day),
          isFalse,
        );
        expect(
          f.matches(
            entry('1', date: day.toUtc().millisecondsSinceEpoch - 1),
            day,
          ),
          isFalse,
        );
      }
    },
  );
  test(
    'matches ReportLab reference bar-for-bar for numeric lengths 1 through 32',
    () {
      final fixture =
          jsonDecode(
                File(
                  'test/fixtures/barcode_printing/reference_code128.json',
                ).readAsStringSync(),
              )
              as Map;
      for (final testCase in fixture['cases'] as List) {
        final code = testCase['code'] as String;
        final bars = BarcodeCatalogPdf.symbolFor(code)
            .make(code, width: 1000, height: 20, drawText: false)
            .whereType<BarcodeBar>()
            .toList();
        final module = 1000 / BarcodeCatalogPdf.moduleCount(code);
        final pattern = bars.map((b) => (b.width / module).round()).join();
        expect(
          pattern,
          testCase['pattern'],
          reason: 'ReportLab pattern for $code',
        );
        expect(
          BarcodeCatalogPdf.moduleCount(code),
          testCase['units'],
          reason: code,
        );
      }
    },
  );
  test(
    'reference display names collapse whitespace and avoid duplicate variant names',
    () {
      expect(
        const BarcodePrintEntry(
          variantId: 'v',
          articleName: '  Café  molido ',
          variantName: 'café molido',
          code: '00123',
          accredited: true,
        ).name,
        'Café molido',
      );
      expect(
        const BarcodePrintEntry(
          variantId: 'v',
          articleName: 'Café',
          variantName: '  Mediano ',
          code: '00123',
          accredited: true,
        ).name,
        'Café - Mediano',
      );
    },
  );
  test(
    'actual Code128 module, quiet zones, 32 digits and incompatible columns',
    () async {
      final e = entry('1', code: '29010000123456780000000000000001');
      expect(BarcodeCatalogPdf.moduleCount(e.code), 211);
      expect(
        BarcodeCatalogPdf.moduleWidth(e.code, 180),
        greaterThanOrEqualTo(BarcodeCatalogPdf.minModule),
      );
      final renderer = BarcodeCatalogPdf();
      final d = await renderer.generate([e, entry('2', code: '00000000123')]);
      expect(d.codes, 2);
      expect(d.pages, 1);
      expect(d.columns, 2);
      expect(String.fromCharCodes(d.bytes.take(5)), '%PDF-');
      for (final n in [3, 4]) {
        await expectLater(
          renderer.generate([e], columns: n),
          throwsFormatException,
        );
      }
      await expectLater(renderer.generate([]), throwsFormatException);
      await expectLater(renderer.generate([e, e]), throwsFormatException);
    },
  );
  test(
    'short codes retain reference geometry in 3 and 4 columns on Carta and A4',
    () async {
      final rows = [
        for (var i = 1; i <= 40; i++)
          entry(
            '$i',
            code: i.toString().padLeft(10, '0'),
            name: 'Café de especialidad de la sierra cosecha seleccionada $i',
          ),
      ];
      final output = Platform.environment['BARCODE_LAYOUT_PDF_DIR'];
      for (final paper in [PdfPageFormat.letter, PdfPageFormat.a4]) {
        for (final columns in [3, 4]) {
          final document = await BarcodeCatalogPdf().generate(
            rows,
            paper: paper,
            columns: columns,
          );
          expect(document.codes, 40);
          expect(document.columns, columns);
          expect(document.pages, greaterThan(0));
          if (output != null) {
            await Directory(output).create(recursive: true);
            await File(
              '$output/${paper == PdfPageFormat.letter ? 'carta' : 'a4'}-$columns.pdf',
            ).writeAsBytes(document.bytes);
          }
        }
      }
    },
  );
  test(
    'new generated codes fit four columns on both papers at the real minimum module',
    () async {
      final rows = [
        for (var i = 1; i <= 40; i++)
          entry(
            '$i',
            code: serverBarcode(i, formatVersion: 2),
            name: 'Artículo generado $i',
            category: i <= 30 ? 'server' : null,
            categoryName: 'Códigos cortos',
          ),
        entry(
          'standalone',
          code: standaloneCompactBarcode('123456789012', 1),
          name: 'Producto sin servidor',
          category: 'standalone',
          categoryName: 'Modo independiente',
        ),
      ];
      for (final paper in [PdfPageFormat.letter, PdfPageFormat.a4]) {
        final document = await BarcodeCatalogPdf().generate(
          rows,
          paper: paper,
          columns: 4,
        );
        expect(document.codes, 41);
        expect(document.columns, 4);
        final width =
            (paper.width -
                    2 * BarcodeCatalogPdf.margin -
                    3 * BarcodeCatalogPdf.gap) /
                4 -
            6 * PdfPageFormat.mm;
        for (final row in rows) {
          expect(
            BarcodeCatalogPdf.moduleWidth(row.code, width),
            greaterThanOrEqualTo(BarcodeCatalogPdf.minModule),
          );
        }
        final output = Platform.environment['BARCODE_COMPACT_SAMPLE_PDF'];
        if (output != null && paper == PdfPageFormat.letter) {
          await File(output).parent.create(recursive: true);
          await File(output).writeAsBytes(document.bytes);
        }
      }
    },
  );
  test(
    'full names, repeated categories, true multipage sample and A4',
    () async {
      final rows = [
        for (var i = 1; i <= 40; i++)
          entry(
            '$i',
            code: i == 1
                ? '00123'
                : i == 2
                ? '29010000123456780000000000000001'
                : i.toString().padLeft(32, '0'),
            name: 'Café de especialidad de la sierra cosecha seleccionada $i',
            category: i <= 34 ? 'coffee' : null,
            categoryName: 'Café y bebidas',
          ),
      ];
      final renderer = BarcodeCatalogPdf();
      final d = await renderer.generate(rows);
      expect(d.pages, greaterThan(2));
      expect(d.codes, 40);
      expect(d.categories, ['Café y bebidas', 'Sin categoría']);
      final a4 = await renderer.generate(rows, paper: PdfPageFormat.a4);
      expect(a4.pages, greaterThan(2));
      final path = Platform.environment['BARCODE_SAMPLE_PDF'];
      if (path != null) {
        await File(path).parent.create(recursive: true);
        await File(path).writeAsBytes(d.bytes);
      }
      await expectLater(
        renderer.generate([entry('1', name: 'Nombre ${'excesivo ' * 2000}')]),
        throwsFormatException,
      );
    },
  );
}
