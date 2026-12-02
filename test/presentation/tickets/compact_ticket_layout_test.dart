import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/printing/printer_profile.dart';
import 'package:pos_flutter/application/tickets/ticket_document.dart';
import 'package:pos_flutter/data/printing/thermal_ticket_band.dart';
import 'package:pos_flutter/data/printing/thermal_ticket_renderer.dart';
import 'package:pos_flutter/presentation/tickets/ticket_image_generator.dart';

import '../../support/thermal_ticket_fixtures.dart';

const _items = [
  ['Refresco', r'$15.00', '2', r'$30.00'],
  ['Azúcar', r'$50.00 / 1 kg', '0.700 kg', r'$35.00'],
  ['Leche', r'$30.00 / 1 L', '1.000 L', r'$30.00'],
];

TicketDocument _ticket({
  List<List<String>> items = _items,
  List<String>? summary,
}) => TicketDocument(
  title: 'RECIBO DE VENTA',
  identifier: 'Recibo # 12345678-1234-1234-1234-123456789012',
  date: '02/12/2026 14:35',
  currency: 'MXN',
  details: const ['Cliente: María Muñoz', 'Referencia: SPEI-42'],
  summary: summary,
  itemRows: items,
  totals: const [
    ('Subtotal', r'$95.00'),
    ('Total general', r'$95.00'),
    ('Efectivo recibido', r'$100.00'),
    ('Cambio', r'$5.00'),
  ],
);

int _height(List<ThermalTicketBand> bands) =>
    bands.fold(0, (height, band) => height + band.height);

List<int> _raster(List<ThermalTicketBand> bands) => [
  for (final band in bands) ...band.raster,
];

Future<int> _previewHeight(TicketDocument ticket) async {
  final codec = await ui.instantiateImageCodec(
    await TicketImageGenerator().generate(ticket),
  );
  try {
    final image = (await codec.getNextFrame()).image;
    try {
      return image.height;
    } finally {
      image.dispose();
    }
  } finally {
    codec.dispose();
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    // Real, bundled glyphs keep the layout checks portable across platforms.
    await (FontLoader('Roboto')..addFont(
          File(
            'assets/fonts/Vera.ttf',
          ).readAsBytes().then(ByteData.sublistView),
        ))
        .load();
  });

  for (final paper in PrinterPaper.values) {
    final profile = thermalProfile(paper: paper);
    Future<List<ThermalTicketBand>> render(TicketDocument ticket) =>
        const ThermalTicketRenderer().render(ticket, profile).toList();

    test(
      '${paper.name}: short items occupy two lines or one table row',
      () async {
        final empty = await render(_ticket(items: const []));
        final populated = await render(_ticket());
        expect(
          _height(populated) - _height(empty),
          lessThanOrEqualTo(paper == PrinterPaper.mm58 ? 210 : 108),
        );
      },
    );

    test(
      '${paper.name}: long cells keep their final text after wrapping',
      () async {
        final cells = [
          '${'Producto con nombre largo y variante\n' * 6}FINAL',
          r'$12345678901234567890.00 / 100 kg',
          '1234567890.750 kg',
          'Importe no disponible',
        ];
        final original = await render(_ticket(items: [cells]));
        for (var i = 0; i < cells.length; i++) {
          final changed = [...cells];
          changed[i] = '${changed[i]} Z';
          expect(
            listEquals(
              _raster(original),
              _raster(await render(_ticket(items: [changed]))),
            ),
            isFalse,
            reason: 'The end of item cell $i must still be rendered.',
          );
        }
        expect(
          _height(original),
          greaterThan(_height(await render(_ticket()))),
        );
      },
    );

    test('${paper.name}: summary omits only the repeated amount', () async {
      final repeated = await render(
        _ticket(
          summary: const [
            'Efectivo',
            '3',
            '2 pzas · 0.700 kg · 1.000 L',
            r'$95.00',
          ],
        ),
      );
      final different = await render(
        _ticket(
          summary: const [
            'Efectivo',
            '3',
            '2 pzas · 0.700 kg · 1.000 L',
            r'$96.00',
          ],
        ),
      );
      expect(_height(different), greaterThan(_height(repeated)));
    });
  }

  test('80 mm with a narrow printable area uses the 58 mm layout', () async {
    final narrow = await const ThermalTicketRenderer()
        .render(_ticket(), thermalProfile())
        .toList();
    final custom = await const ThermalTicketRenderer()
        .render(_ticket(), thermalProfile(paper: PrinterPaper.mm80, width: 384))
        .toList();
    expect(_raster(custom), _raster(narrow));
  });

  test(
    'shared preview uses compact rows and retains non-repeated amounts',
    () async {
      final empty = await _previewHeight(_ticket(items: const []));
      final populated = await _previewHeight(_ticket());
      expect(populated - empty, lessThanOrEqualTo(180));
      final repeated = await _previewHeight(
        _ticket(
          summary: const [
            'Efectivo',
            '3',
            '2 pzas · 0.700 kg · 1.000 L',
            r'$95.00',
          ],
        ),
      );
      final different = await _previewHeight(
        _ticket(
          summary: const [
            'Efectivo',
            '3',
            '2 pzas · 0.700 kg · 1.000 L',
            r'$96.00',
          ],
        ),
      );
      expect(different, greaterThan(repeated));
    },
  );
}
