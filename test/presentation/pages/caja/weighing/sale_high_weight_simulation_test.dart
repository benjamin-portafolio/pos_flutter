import 'dart:convert';
import 'dart:io';

import 'package:drift/drift.dart' show Value;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/weighing/scale_session_service.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/drift/drift_confirmed_sale_store.dart';
import 'package:pos_flutter/data/repositories/confirmed_sale_repository_impl.dart';
import 'package:pos_flutter/data/repositories/producto_repository_impl.dart';
import 'package:pos_flutter/data/repositories/sale_draft_repository_impl.dart';
import 'package:pos_flutter/data/weighing/windows_scale_gateway.dart';
import 'package:pos_flutter/domain/inventario/inventory_unit_ids.dart';
import 'package:pos_flutter/presentation/pages/caja/models/sale_receipt_display.dart';
import 'package:pos_flutter/presentation/pages/caja/weighing/sale_weighing_controller.dart';

import '../../../../support/quotation_harness.dart';
import 'sale_weighing_controller_test.dart' show profile;

void main() {
  for (final mode in AppMode.values) {
    for (final inGrams in [false, true]) {
      test('simula bytes 9.999/10/10.310/12.345/40 kg hasta ticket reabierto '
          '${mode.name}, venta en ${inGrams ? 'g' : 'kg'}', () async {
        final directory = await Directory.systemTemp.createTemp('high-weight-');
        final path = '${directory.path}/test.sqlite';
        final harness = QuotationHarness(
          database: AppDatabase.forTesting(NativeDatabase(File(path))),
          mode: mode,
        );
        var frame = '';
        var closes = 0;
        // Only the OS/serial boundary is simulated. Gateway, parser, session,
        // sale calculations, commands, events and SQLite use production code.
        final gateway = WindowsScaleGateway(
          isWindows: true,
          operation: (name, _) async => switch (name) {
            'list' => [
              {
                'port': profile.port,
                'name': 'Rhino simulada',
                'systemId': profile.systemId,
              },
            ],
            'open' => {'handle': 42, 'configured': true},
            'query' => ascii.encode(frame),
            'close' => ++closes > 0,
            _ => throw StateError(name),
          },
        );
        final service = ScaleSessionService(gateway);
        try {
          await harness.seed();
          await harness.db.productoDao.actualizarVariante(
            QuotationHarness.measuredId,
            const ProductVariantsCompanion(salePriceMinor: Value(5000)),
          );
          if (inGrams) {
            await harness.db.productoDao.actualizarProducto(
              QuotationHarness.measuredProductId,
              const ProductsCompanion(saleUnitId: Value(InventoryUnitIds.gram)),
            );
          }
          final products = ProductoRepositoryImpl(
            productoDao: harness.db.productoDao,
          );
          final drafts = SaleDraftRepositoryImpl(
            saleDao: harness.db.saleDao,
            userId: harness.context.userId,
            deviceId: harness.context.deviceId,
          );
          final conditions = (await products.obtenerCondicionesVentaMedida(
            QuotationHarness.measuredId,
          ))!;
          var totalGrams = 0;
          for (final sample in [
            (frame: '  9.999 kg\r', grams: 9999),
            (frame: ' 1 0.000 kg\r', grams: 10000),
            (frame: ' 1 0.310 kg\r', grams: 10310),
            (frame: ' 1 2.345 kg\r', grams: 12345),
            (frame: ' 4 0.000 kg\r\n', grams: 40000),
          ]) {
            frame = sample.frame;
            final controller = SaleWeighingController(
              conditions: conditions,
              profile: profile,
              service: service,
              draft: drafts.watchCurrentDraft(),
            );
            try {
              controller.start();
              final deadline = DateTime.now().add(const Duration(seconds: 5));
              while (!controller.canAccept) {
                if (DateTime.now().isAfter(deadline)) {
                  fail('Peso no disponible: $frame; ${controller.error}');
                }
                await Future<void>.delayed(const Duration(milliseconds: 1));
              }
              expect(controller.capture!.measuredQuantityAtomic, sample.grams);
              expect(controller.capture!.totalMinor, sample.grams * 5);
              totalGrams += sample.grams;
              expect(
                (controller.accumulated ?? controller.capture)!.totalMinor,
                totalGrams * 5,
              );
              controller.presented(controller.revision);
              final result = controller.accept(controller.revision)!;
              await controller.stop();
              await harness.drafts.agregar(
                result.toCommand(QuotationHarness.measuredId),
              );
              final persisted = (await drafts.watchCurrentDraft().first)!;
              expect(persisted.items.single.measuredQuantityAtomic, totalGrams);
              expect(persisted.totalMinor, totalGrams * 5);
            } finally {
              controller.dispose();
              await controller.stop();
            }
          }
          expect(closes, 5);
          // Isolated synthetic confirmation; no real payment or printing.
          await harness.confirm();
          await harness.db.close();
          final reopened = AppDatabase.forTesting(NativeDatabase(File(path)));
          try {
            final sale = (await ConfirmedSaleRepositoryImpl(
              DriftConfirmedSaleStore(reopened),
            ).watchSales().first).single;
            expect(sale.items.single.measuredQuantityAtomic, 82654);
            expect(sale.totalMinor, 413270);
            final ticket = SaleReceiptDisplay(sale).ticket;
            expect(
              ticket.itemRows.single[2],
              inGrams ? '82654 g' : '82.654 kg',
            );
            expect(ticket.itemRows.single[3], r'$4132.70');
            expect(ticket.totals, contains(('Total general', r'$4132.70')));
          } finally {
            await reopened.close();
          }
        } finally {
          await service.dispose();
          await harness.dispose();
          await directory.delete(recursive: true);
        }
      });
    }
  }
}
