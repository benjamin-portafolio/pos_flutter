import 'dart:convert';
import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/sync/models/sync_event.dart';
import 'package:pos_flutter/data/repositories/confirmed_sale_repository_impl.dart';
import 'package:pos_flutter/domain/repositories/confirmed_sale_repository.dart';
import 'package:pos_flutter/domain/ventas/confirmed_sale.dart';
import 'package:pos_flutter/presentation/pages/caja/sale_receipt_screen.dart';
import 'package:pos_flutter/presentation/tickets/ticket_print_action.dart';
import 'pump_receipt_image.dart';

class _Sales implements ConfirmedSaleRepository {
  _Sales(this.sale);
  final ConfirmedSale sale;
  @override
  Stream<List<ConfirmedSale>> watchSales() => Stream.value([sale]);
}

void main() {
  setUpAll(() async {
    for (final entry in {
      'Roboto':
          '/opt/homebrew/share/flutter/engine/src/flutter/txt/third_party/fonts/Roboto-Regular.ttf',
      'MaterialIcons':
          '/opt/homebrew/share/flutter/bin/cache/artifacts/material_fonts/MaterialIcons-Regular.otf',
    }.entries) {
      await (FontLoader(entry.key)..addFont(
            File(entry.value).readAsBytes().then(ByteData.sublistView),
          ))
          .load();
    }
  });
  testWidgets('S5 ticket digital and reprint preserve the HTTP sale', (
    tester,
  ) async {
    final input = File(Platform.environment['POS_LINE_S5_HTTP']!);
    final root = input.parent.parent;
    final record =
        jsonDecode(File('${root.path}/http-cash.json').readAsStringSync())
            as Map;
    final sale = ConfirmedSaleRepositoryImpl.fromEvent(
      SyncEvent.fromJson(
        Map<String, Object?>.from(record['confirmation'] as Map),
      ),
    );
    tester.view.devicePixelRatio = 1;
    tester.view.physicalSize = const Size(700, 2200);
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final boundary = GlobalKey();
    for (var i = 0; i < 2; i++) {
      await tester.pumpWidget(
        RepaintBoundary(
          key: boundary,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: ThemeData(fontFamily: 'Roboto'),
            home: SaleReceiptScreen(
              key: ValueKey(i),
              saleId: sale.id,
              repository: _Sales(sale),
            ),
          ),
        ),
      );
      await pumpReceiptImage(tester);
      final receipt = tester.widget<Image>(find.byType(Image));
      expect(receipt.semanticLabel, contains(r'$90.00 / 1 kg'));
      expect(receipt.semanticLabel, contains(r'$63.00'));
      expect(receipt.semanticLabel, contains(r'$31.82'));
      expect(receipt.semanticLabel, isNot(contains('s5-owner')));
      final print = tester.widget<TicketPrintAction>(
        find.byType(TicketPrintAction),
      );
      expect(print.document, isNotNull);
      await tester.runAsync(() async {
        final render =
            boundary.currentContext!.findRenderObject()!
                as RenderRepaintBoundary;
        final image = await render.toImage();
        final bytes = (await image.toByteData(format: ui.ImageByteFormat.png))!;
        final directory = Directory('${root.path}/capturas')..createSync();
        File(
          '${directory.path}/ticket-http-${i + 1}.png',
        ).writeAsBytesSync(bytes.buffer.asUint8List());
        image.dispose();
      });
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pumpAndSettle();
  });
}
