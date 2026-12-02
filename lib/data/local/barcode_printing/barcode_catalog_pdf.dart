import 'package:flutter/services.dart';
import 'dart:math' as math;
import 'package:barcode/barcode.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import 'package:unorm_dart/unorm_dart.dart' as unorm;
import '../../../application/barcode_printing/barcode_print_document.dart';
import '../../../application/barcode_printing/barcode_print_entry.dart';
import '../../../application/barcode_printing/barcode_print_renderer.dart';

/// Same physical geometry as generar_catalogo_barras.py. Paginates before drawing;
/// each complete row/card and its category heading fit on exactly one page.
class BarcodeCatalogPdf implements BarcodePrintRenderer {
  static const mm = PdfPageFormat.mm;
  static const minModule = .254 * mm;
  static const margin = 10 * mm;
  static const gap = 3 * mm;
  static const categoryHeight = 8 * mm;
  // ReportLab uses B for unpaired digits and C for numeric pairs.
  static final _numeric = Barcode.code128(useCode128A: false);
  static final _short = Barcode.code128(useCode128A: false, useCode128C: false);
  // With three digits ReportLab keeps B throughout rather than C→B.
  static Barcode symbolFor(String code) => code.length == 3 ? _short : _numeric;

  /// Measures encoded modules; moduleWidth adds ten quiet modules on each side.
  static double moduleCount(String code) {
    final symbol = symbolFor(code);
    symbol.verify(code);
    final bars = symbol
        .make(code, width: 1000, height: 20, drawText: false)
        .whereType<BarcodeBar>();
    final smallest = bars.map((b) => b.width).reduce(math.min);
    return (1000 / smallest).roundToDouble();
  }

  static double moduleWidth(String code, double available) =>
      math.min(.33 * mm, available / (moduleCount(code) + 20));
  static String _key(String text) =>
      unorm.nfd(text).replaceAll(RegExp(r'[\u0300-\u036f]'), '').toLowerCase();

  @override
  Future<BarcodePrintDocument> generate(
    List<BarcodePrintEntry> entries, {
    PdfPageFormat paper = PdfPageFormat.letter,
    int columns = 2,
  }) async {
    if (entries.isEmpty) {
      throw const FormatException('Selecciona al menos un código.');
    }
    if (![2, 3, 4].contains(columns)) {
      throw const FormatException('Elige 2, 3 o 4 columnas.');
    }
    if (paper != PdfPageFormat.letter && paper != PdfPageFormat.a4) {
      throw const FormatException('Elige Carta o A4.');
    }
    final seen = <String>{};
    for (final e in entries) {
      if (!e.accredited || !RegExp(r'^\d{1,32}$').hasMatch(e.code)) {
        throw FormatException('Código no acreditado: ${e.code}.');
      }
      if (!seen.add(e.code)) {
        throw FormatException('Código ambiguo: ${e.code}.');
      }
    }
    final pdf = pw.Document(title: 'Catálogo de caja', author: 'POS');
    // Cached asset loads can be SynchronousFuture; normalize them so repeated
    // renders also complete and report validation errors through ordinary futures.
    final fonts = await Future.wait([
      Future.value(rootBundle.load('assets/fonts/Vera.ttf')),
      Future.value(rootBundle.load('assets/fonts/VeraBd.ttf')),
    ]);
    final regular = PdfTtfFont(pdf.document, fonts[0]);
    final font = PdfTtfFont(pdf.document, fonts[1]);
    final width = (paper.width - 2 * margin - (columns - 1) * gap) / columns;
    final textWidth = width - 6 * mm;
    final sorted = [...entries]
      ..sort((a, b) {
        final noCategory = (a.categoryId == null ? 1 : 0).compareTo(
          b.categoryId == null ? 1 : 0,
        );
        if (noCategory != 0) return noCategory;
        final c = _key(a.category).compareTo(_key(b.category));
        if (c != 0) return c;
        final n = _key(a.name).compareTo(_key(b.name));
        return n != 0 ? n : a.variantId.compareTo(b.variantId);
      });
    final groups = <String?, List<_Card>>{};
    for (final e in sorted) {
      if (moduleWidth(e.code, textWidth) < minModule - .00001) {
        throw FormatException(
          'El código ${e.code} no cabe en $columns columnas. Selecciona menos columnas para conservar su legibilidad.',
        );
      }
      groups
          .putIfAbsent(e.categoryId, () => [])
          .add(_Card(e, _wrap(e.name, textWidth, font, 9.2)));
    }
    final pages = <List<_Block>>[];
    var blocks = <_Block>[];
    var y = 28 * mm;
    final bottom = paper.height - 18 * mm;
    void nextPage() {
      if (blocks.isNotEmpty) pages.add(blocks);
      blocks = [];
      y = 28 * mm;
    }

    for (final cards in groups.values) {
      var continuation = false;
      void heading() {
        final label =
            '${cards.first.entry.category}${continuation ? ' (continuación)' : ''}';
        blocks.add(_Block.heading(y, label));
        y += categoryHeight;
      }

      for (var i = 0; i < cards.length; i += columns) {
        final row = cards.sublist(i, math.min(i + columns, cards.length));
        final height = math.max(
          27 * mm,
          30 + 11 * mm + row.map((c) => c.lines.length).reduce(math.max) * 11,
        );
        if (height + categoryHeight > bottom - 28 * mm) {
          throw const FormatException(
            'Un nombre es demasiado largo para una tarjeta completa en la hoja.',
          );
        }
        if (i == 0) {
          if (y + categoryHeight + height > bottom) nextPage();
          heading();
        } else if (y + height > bottom) {
          nextPage();
          continuation = true;
          heading();
        }
        blocks.add(_Block.row(y, height, row));
        y += height;
      }
      y += gap;
    }
    nextPage();
    for (var index = 0; index < pages.length; index++) {
      final pageBlocks = pages[index];
      pdf.addPage(
        pw.Page(
          pageFormat: paper,
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.CustomPaint(
            size: PdfPoint(paper.width, paper.height),
            painter: (canvas, _) => _paintPage(
              canvas,
              paper,
              pageBlocks,
              width,
              regular,
              font,
              entries.length,
              index + 1,
              pages.length,
            ),
          ),
        ),
      );
    }
    return BarcodePrintDocument(
      bytes: await pdf.save(),
      pages: pages.length,
      codes: entries.length,
      categories: groups.values.map((c) => c.first.entry.category).toList(),
      paper: paper,
      columns: columns,
    );
  }

  /// Baselines and physical dimensions match the ReportLab reference directly.
  /// Using one canvas avoids widget font/line-box offsets changing its geometry.
  static void _paintPage(
    PdfGraphics canvas,
    PdfPageFormat paper,
    List<_Block> blocks,
    double cardWidth,
    PdfFont regular,
    PdfFont bold,
    int codes,
    int page,
    int pages,
  ) {
    double textWidth(String text, PdfFont font, double size) =>
        font.stringMetrics(text).advanceWidth * size;
    void centered(
      String text,
      double size,
      double center,
      double baseline,
      PdfFont font,
    ) {
      canvas.drawString(
        font,
        size,
        text,
        center - textWidth(text, font, size) / 2,
        baseline,
      );
    }

    canvas.setFillColor(PdfColors.black);
    canvas.drawString(
      bold,
      14,
      'Catálogo de caja',
      margin,
      paper.height - 14 * mm,
    );
    canvas.drawString(
      regular,
      8,
      '$codes códigos / variantes · Consulta por categoría',
      margin,
      paper.height - 20 * mm,
    );
    canvas
      ..setStrokeColor(PdfColor.fromHex('#CBD0CE'))
      ..drawLine(
        margin,
        paper.height - 23 * mm,
        paper.width - margin,
        paper.height - 23 * mm,
      )
      ..strokePath();
    for (final block in blocks) {
      final top = paper.height - block.y;
      if (block.label case final label?) {
        canvas
          ..setFillColor(PdfColor.fromHex('#E9EEEB'))
          ..drawRect(margin, top - 6.5 * mm, paper.width - 2 * margin, 6.5 * mm)
          ..fillPath()
          ..setFillColor(PdfColors.black);
        var size = 10.0;
        while (textWidth(label, bold, size) >
            paper.width - 2 * margin - 6 * mm) {
          size -= .5;
        }
        canvas.drawString(bold, size, label, margin + 3 * mm, top - 4.6 * mm);
        continue;
      }
      final bottom = top - block.height;
      for (var column = 0; column < block.cards.length; column++) {
        final card = block.cards[column];
        final left = margin + column * (cardWidth + gap);
        canvas
          ..setStrokeColor(PdfColor.fromHex('#D8DEDA'))
          ..setLineWidth(.4)
          ..drawRRect(
            left,
            bottom + mm,
            cardWidth,
            block.height - 2 * mm,
            2 * mm,
            2 * mm,
          )
          ..strokePath()
          ..setFillColor(PdfColors.black);
        for (var line = 0; line < card.lines.length; line++) {
          centered(
            card.lines[line],
            9.2,
            left + cardWidth / 2,
            top - 13 - line * 11,
            bold,
          );
        }
        final module = moduleWidth(card.entry.code, cardWidth - 6 * mm);
        final barsWidth = moduleCount(card.entry.code) * module;
        // Ten modules of untouched white paper on each side, as in the script.
        final barsLeft = left + (cardWidth - barsWidth) / 2;
        for (final bar
            in symbolFor(card.entry.code)
                .make(
                  card.entry.code,
                  width: barsWidth,
                  height: 11 * mm,
                  drawText: false,
                )
                .whereType<BarcodeBar>()) {
          if (bar.black) {
            canvas.drawRect(
              barsLeft + bar.left,
              bottom + 16,
              bar.width,
              bar.height,
            );
          }
        }
        canvas.fillPath();
        centered(
          card.entry.code,
          7.2,
          left + cardWidth / 2,
          bottom + 6,
          regular,
        );
      }
    }
    canvas.setFillColor(PdfColor.fromHex('#4F5A54'));
    canvas.drawString(
      regular,
      7,
      'Imprimir a tamaño real (100%).',
      margin,
      9 * mm,
    );
    final number = 'Página $page de $pages';
    canvas.drawString(
      regular,
      7,
      number,
      paper.width - margin - textWidth(number, regular, 7),
      9 * mm,
    );
  }

  static List<String> _wrap(
    String text,
    double width,
    PdfFont font,
    double size,
  ) {
    final lines = <String>[];
    var line = '';
    // Split oversized words too; preserve all characters instead of truncating.
    for (final word in text.split(RegExp(r'\s+'))) {
      final candidate = line.isEmpty ? word : '$line $word';
      if (font.stringMetrics(candidate).advanceWidth * size <= width) {
        line = candidate;
        continue;
      }
      if (line.isNotEmpty) {
        lines.add(line);
        line = '';
      }
      for (final rune in word.runes) {
        final char = String.fromCharCode(rune);
        if (line.isNotEmpty &&
            font.stringMetrics(line + char).advanceWidth * size > width) {
          lines.add(line);
          line = '';
        }
        line += char;
      }
    }
    if (line.isNotEmpty) lines.add(line);
    return lines.isEmpty ? [''] : lines;
  }
}

class _Card {
  _Card(this.entry, this.lines);
  final BarcodePrintEntry entry;
  final List<String> lines;
}

class _Block {
  _Block.heading(this.y, this.label) : height = 0, cards = const [];
  _Block.row(this.y, this.height, this.cards) : label = null;
  final double y, height;
  final String? label;
  final List<_Card> cards;
}
