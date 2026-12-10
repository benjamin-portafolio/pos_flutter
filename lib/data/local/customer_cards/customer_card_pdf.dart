import '../../../domain/customer_cards/customer_card_code.dart';
import 'dart:math' as math;
import 'package:barcode/barcode.dart';
import 'package:flutter/services.dart';
import 'package:pdf/pdf.dart';
import 'package:pdf/widgets.dart' as pw;
import '../../../application/customer_cards/customer_card_renderer.dart';
import '../../../domain/customer_cards/customer_card.dart';
import '../../../domain/customer_cards/customer_card_snapshot.dart';

/// Renderer específico de tarjetas. Sin dependencia del catálogo ni sus entradas.
class CustomerCardPdf implements CustomerCardRenderer {
  static const mm = PdfPageFormat.mm;
  static final symbol = Barcode.code128(useCode128A: false);
  static double modules(String code) {
    symbol.verify(code);
    final bars = symbol
        .make(code, width: 1000, height: 20, drawText: false)
        .whereType<BarcodeBar>();
    return (1000 / bars.map((b) => b.width).reduce(math.min)).roundToDouble();
  }

  static double moduleWidth(String code) =>
      math.min(.33 * mm, 75 * mm / (modules(code) + 20));
  @override
  Future<Uint8List> render(
    CustomerCardSnapshot s,
    List<CustomerCard> cards, {
    bool example = false,
  }) async {
    if (cards.isEmpty ||
        cards.length > 200 ||
        cards.map((c) => c.code).toSet().length != cards.length) {
      throw const FormatException('Lote PDF inválido.');
    }
    for (final c in cards) {
      if (!CustomerCardCode.isCard(c.code) || moduleWidth(c.code) < .254 * mm) {
        throw const FormatException('Código ilegible en el diseño.');
      }
    }
    final fonts = await Future.wait([
      Future.value(rootBundle.load('assets/fonts/Vera.ttf')),
      Future.value(rootBundle.load('assets/fonts/VeraBd.ttf')),
    ]);
    final regular = pw.Font.ttf(fonts[0]), bold = pw.Font.ttf(fonts[1]);
    final paper = s.paper == 'a4' ? PdfPageFormat.a4 : PdfPageFormat.letter;
    final pdf = pw.Document(
      title: 'Tarjetas de clientes',
      author: 'POS',
      theme: pw.ThemeData.withFont(base: regular, bold: bold),
    );
    final measured = PdfTtfFont(pdf.document, fonts[1]);
    var nameSize = 10.0;
    var nameLines = _wrap(s.businessName, 77 * mm, measured, nameSize);
    while (nameLines.length * nameSize * 1.2 > 14 * mm && nameSize > 6) {
      nameSize -= .25;
      nameLines = _wrap(s.businessName, 77 * mm, measured, nameSize);
    }
    if (nameLines.length * nameSize * 1.2 > 14 * mm) {
      throw const FormatException(
        'El nombre comercial no cabe legiblemente en el diseño.',
      );
    }
    const width = 85 * mm, height = 54 * mm, gap = 4 * mm;
    final left = (paper.width - 2 * width - gap) / 2,
        top = (paper.height - 4 * height - 3 * gap) / 2;
    for (var start = 0; start < cards.length; start += 8) {
      pdf.addPage(
        pw.Page(
          pageFormat: paper,
          margin: pw.EdgeInsets.zero,
          build: (_) => pw.Stack(
            children: [
              for (var i = 0; i < 8 && start + i < cards.length; i++)
                pw.Positioned(
                  left: left + (i % 2) * (width + gap),
                  top: top + (i ~/ 2) * (height + gap),
                  child: pw.Container(
                    width: width,
                    height: height,
                    padding: const pw.EdgeInsets.all(4 * mm),
                    decoration: pw.BoxDecoration(
                      border: pw.Border.all(
                        color: PdfColors.grey500,
                        width: .3,
                      ),
                    ),
                    child: pw.Column(
                      crossAxisAlignment: pw.CrossAxisAlignment.center,
                      children: [
                        pw.SizedBox(
                          height: 14 * mm,
                          child: pw.Center(
                            child: pw.Text(
                              nameLines.join('\n'),
                              textAlign: pw.TextAlign.center,
                              style: pw.TextStyle(
                                font: bold,
                                fontSize: nameSize,
                              ),
                            ),
                          ),
                        ),
                        pw.SizedBox(height: 2 * mm),
                        pw.Text(
                          s.title,
                          style: pw.TextStyle(font: bold, fontSize: 9),
                        ),
                        pw.SizedBox(height: 2 * mm),
                        pw.Text(
                          s.message,
                          style: const pw.TextStyle(fontSize: 7.2),
                        ),
                        pw.SizedBox(height: 3 * mm),
                        // Container adds >=10 quiet modules on both sides; drawText is separate.
                        pw.SizedBox(
                          width: 75 * mm,
                          height: 12 * mm,
                          child: pw.Center(
                            child: pw.BarcodeWidget(
                              barcode: symbol,
                              data: cards[start + i].code,
                              width:
                                  modules(cards[start + i].code) *
                                  moduleWidth(cards[start + i].code),
                              height: 12 * mm,
                              drawText: false,
                            ),
                          ),
                        ),
                        pw.SizedBox(height: 1.5 * mm),
                        pw.Text(
                          cards[start + i].code,
                          style: const pw.TextStyle(fontSize: 8),
                        ),
                      ],
                    ),
                  ),
                ),
              pw.Positioned(
                left: left,
                top: paper.height - 12 * mm,
                child: pw.Text(
                  '${example ? 'EJEMPLO SIN VALIDEZ · ' : ''}Recortar por las guías · Imprimir a tamaño real / 100 % · Hoja ${start ~/ 8 + 1}/${(cards.length + 7) ~/ 8}',
                  style: const pw.TextStyle(
                    fontSize: 7,
                    color: PdfColors.grey700,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
    }
    return pdf.save();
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
