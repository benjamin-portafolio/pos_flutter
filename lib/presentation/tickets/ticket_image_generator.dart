import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:flutter/painting.dart';

import '../../application/tickets/ticket_document.dart';

/// Dibuja el ticket completo en PNG, independientemente del área visible.
class TicketImageGenerator {
  static const double width = 440;
  static const double _pixelRatio = 2;
  static const double _margin = 16;
  static const double _contentWidth = width - _margin * 2;

  Future<Uint8List> generate(TicketDocument ticket) async {
    final recorder = ui.PictureRecorder();
    final canvas = Canvas(recorder)..scale(_pixelRatio);
    canvas.drawPaint(Paint()..color = const Color(0xFFFFFFFF));
    double y = 16;

    void text(String value, {bool bold = false, double size = 15}) {
      final painter = _text(value, _contentWidth, bold: bold, size: size);
      painter.paint(canvas, Offset(_margin, y));
      y += painter.height + 4;
      painter.dispose();
    }

    void rule({bool strong = false}) {
      canvas.drawLine(
        Offset(_margin, y),
        Offset(width - _margin, y),
        Paint()
          ..color = Color(strong ? 0xFF414141 : 0xFFD2D2D2)
          ..strokeWidth = strong ? 2 : 1,
      );
      y += 8;
    }

    void row(
      List<String> cells,
      List<double> fractions, {
      bool header = false,
      bool bold = false,
      double size = 15,
    }) {
      final painters = <TextPainter>[];
      for (var i = 0; i < cells.length; i++) {
        painters.add(
          _text(
            cells[i],
            _contentWidth * fractions[i] - 8,
            bold: bold || header,
            size: header ? 14 : size,
            align: i == cells.length - 1 ? TextAlign.right : TextAlign.left,
          ),
        );
      }
      final height = painters.map((p) => p.height).reduce(math.max) + 6;
      if (header) {
        canvas.drawRect(
          Rect.fromLTWH(_margin, y, _contentWidth, height),
          Paint()..color = const Color(0xFFF0F0F0),
        );
      }
      double x = _margin;
      for (var i = 0; i < painters.length; i++) {
        painters[i].paint(canvas, Offset(x + 4, y + 3));
        x += _contentWidth * fractions[i];
        painters[i].dispose();
      }
      y += height;
    }

    if (ticket.businessName case final name?) {
      text(name, bold: true, size: 22);
    }
    text(ticket.title, bold: true, size: 20);
    text(ticket.identifier, size: 13);
    row(
      ['${ticket.dateLabel}: ${ticket.date}', ticket.currency],
      [0.84, 0.16],
      size: 13,
    );
    for (final detail in ticket.details) {
      text(detail, size: 13);
    }
    if (ticket.summary case final summary?) {
      text('${summary[0]} · ${summary[1]} productos · ${summary[2]}', size: 13);
      if (!ticket.totals.any((total) => total.$2 == summary[3])) {
        text('Monto: ${summary[3]}', size: 13);
      }
    }
    rule();
    const itemWidths = [0.32, 0.20, 0.28, 0.20];
    if (ticket.showItemHeader) {
      row(
        [
          ticket.itemColumnLabels[0],
          ticket.itemColumnLabels[2],
          ticket.itemColumnLabels[1],
          ticket.itemColumnLabels[3],
        ],
        itemWidths,
        header: true,
      );
    }
    for (final item in ticket.itemRows) {
      row([item[0], item[2], item[1], item[3]], itemWidths);
    }
    y += 4;
    rule(strong: true);
    for (final total in ticket.totals) {
      row(
        [total.$1 == 'Total general' ? 'TOTAL' : total.$1, total.$2],
        [0.60, 0.40],
        bold: total.$1 == 'Total general',
      );
    }
    if (ticket.footer case final footer?) {
      text(footer, size: 14);
    }
    y += 16;

    final picture = recorder.endRecording();
    try {
      final image = await picture.toImage(
        (width * _pixelRatio).ceil(),
        (y * _pixelRatio).ceil(),
      );
      try {
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        if (data == null) throw StateError('No se pudo generar el ticket.');
        return data.buffer.asUint8List(data.offsetInBytes, data.lengthInBytes);
      } finally {
        image.dispose();
      }
    } finally {
      picture.dispose();
    }
  }

  TextPainter _text(
    String text,
    double width, {
    required bool bold,
    required double size,
    TextAlign align = TextAlign.left,
  }) => TextPainter(
    text: TextSpan(
      text: text,
      style: TextStyle(
        fontFamily: 'Roboto',
        color: const Color(0xFF383838),
        fontSize: size,
        height: 1.3,
        fontWeight: bold ? FontWeight.w600 : FontWeight.w400,
      ),
    ),
    textDirection: TextDirection.ltr,
    textAlign: align,
  )..layout(minWidth: width, maxWidth: width);
}
