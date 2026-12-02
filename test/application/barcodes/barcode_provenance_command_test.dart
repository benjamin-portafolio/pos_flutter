import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/commands/articulos/crear_articulo_command.dart';
import 'package:pos_flutter/application/commands/articulos/crear_articulo_variante_command.dart';
import 'package:pos_flutter/application/commands/articulos/asignar_codigo_barras_variante_command.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/data/local/barcodes/drift_barcode_allocation_store.dart';
import 'package:pos_flutter/data/local/barcodes/barcode_consumption_fence.dart';
import 'package:pos_flutter/application/sync/payloads/producto_creado_payload.dart';
import '../../support/product_supplier_harness.dart';

void main() {
  for (final mode in AppMode.values) {
    test(
      '${mode.name}: generated provenance follows command/event/projection; stale assignment cannot overwrite',
      () async {
        final h = ProductSupplierHarness(mode: mode);
        final dir = await Directory.systemTemp.createTemp('barcode-command-');
        addTearDown(() async {
          await h.dispose();
          await dir.delete(recursive: true);
        });
        final allocation = DriftBarcodeAllocationStore(
          db: h.db,
          installationId: h.tracking.context.deviceId,
          fence: BarcodeConsumptionFence(File('${dir.path}/fence')),
        );
        final first = await allocation.consumeStandalone();
        await h.commands.crearArticulo(
          CrearArticuloCommand.conVariantes(
            nombre: 'Generated',
            variantes: [
              CrearArticuloVarianteCommand(
                nombre: null,
                precioVenta: '10',
                costoEstandar: null,
                codigoBarras: first,
                barcodeSource: 'generated',
              ),
            ],
          ),
        );
        final creation = h.appends.last.event;
        final state = await h.tracking.products.snapshot(creation.aggregateId);
        final variant = state.variantes.single;
        expect(variant.codigoBarras, first);
        expect(variant.barcodeSource, 'generated');
        expect(variant.barcodeGeneratedAtMs, isNotNull);
        expect(
          ProductoCreadoPayload.fromJson(
            creation.payload,
          ).variantes.single.barcodeGeneratedAtMs,
          variant.barcodeGeneratedAtMs,
        );
        expect(
          (await h.repository.obtenerDetalle(
            creation.aggregateId,
          ))!.variantes.single.barcodeSource,
          'generated',
        );
        expect(
          ProductoCreadoPayload.fromJson(
            creation.payload,
          ).variantes.single.barcodeSource,
          'generated',
        );
        final count = (await h.db.select(h.db.events).get()).length;
        await h.commands.asignarCodigoBarrasVariante(
          AsignarCodigoBarrasVarianteCommand(
            productId: creation.aggregateId,
            variantId: variant.id,
            baseEventId: creation.eventId,
            codigoBarras: first,
          ),
        );
        expect((await h.db.select(h.db.events).get()).length, count);
        await h.commands.asignarCodigoBarrasVariante(
          AsignarCodigoBarrasVarianteCommand(
            productId: creation.aggregateId,
            variantId: variant.id,
            baseEventId: creation.eventId,
            codigoBarras: '001234',
          ),
        );
        expect(
          (await h.tracking.products.snapshot(
            creation.aggregateId,
          )).variantes.single.barcodeSource,
          'scanned',
        );
        await expectLater(
          h.commands.asignarCodigoBarrasVariante(
            AsignarCodigoBarrasVarianteCommand(
              productId: creation.aggregateId,
              variantId: variant.id,
              baseEventId: creation.eventId,
              codigoBarras: '999',
            ),
          ),
          throwsStateError,
        );
        expect(
          (await h.tracking.products.snapshot(
            creation.aggregateId,
          )).variantes.single.codigoBarras,
          '001234',
        );
        if (mode == AppMode.standalone) {
          expect(await h.db.select(h.db.eventRefs).get(), isEmpty);
          expect(
            (await h.db.select(h.db.events).get()).every(
              (e) => e.deliveryStatus == 'not_required',
            ),
            isTrue,
          );
        }
      },
    );
  }
}
