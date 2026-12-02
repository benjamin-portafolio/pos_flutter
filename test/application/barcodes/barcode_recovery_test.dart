import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/commands/articulos/crear_articulo_command.dart';
import 'package:pos_flutter/application/commands/articulos/crear_articulo_variante_command.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/data/local/barcodes/barcode_consumption_fence.dart';
import 'package:pos_flutter/data/local/barcodes/drift_barcode_allocation_store.dart';
import 'package:pos_flutter/data/local/barcodes/drift_barcode_provenance_store.dart';
import 'package:pos_flutter/data/local/recovery/recovery_bootstrap_row_mapper.dart';
import 'package:pos_flutter/data/local/recovery/recovery_columns.dart';
import 'package:pos_flutter/domain/articulos/barcode_source.dart';
import '../../support/product_supplier_harness.dart';

void main() {
  test(
    'official pull recreates generated identity without copying consumable blocks',
    () async {
      final issuer = ProductSupplierHarness(mode: AppMode.serverSync);
      final receiving = ProductSupplierHarness(mode: AppMode.serverSync);
      final dir = await Directory.systemTemp.createTemp('barcode-recovery-');
      addTearDown(() async {
        await issuer.dispose();
        await receiving.dispose();
        await dir.delete(recursive: true);
      });
      final store = DriftBarcodeAllocationStore(
        db: issuer.db,
        installationId: issuer.tracking.context.deviceId,
        fence: BarcodeConsumptionFence(File('${dir.path}/fence')),
      );
      final request = await store.createRequest('single');
      final code = await store.acceptSingle(request, {
        'block_id': request,
        'installation_id': issuer.tracking.context.deviceId,
        'kind': 'single',
        'range_start': '1',
        'range_end': '1',
        'barcode': serverBarcode(1),
        'generated_at_ms': 1796000000123,
      });
      await issuer.commands.crearArticulo(
        CrearArticuloCommand.conVariantes(
          nombre: 'Official generated',
          variantes: [
            CrearArticuloVarianteCommand(
              nombre: null,
              precioVenta: '10',
              costoEstandar: null,
              codigoBarras: code,
              barcodeSource: 'generated',
            ),
          ],
        ),
      );
      final event = issuer.appends.last.event.copyWith(
        serverSequence: 17,
        deliveryStatus: 'delivered',
      );
      await receiving.db.transaction(
        () => receiving.tracking.processor.apply(event),
      );
      final row =
          (await receiving.db.select(receiving.db.productVariants).get())
              .single;
      expect(row.barcode, code);
      expect(row.barcodeSource, 'generated');
      expect(row.barcodeGeneratedAtMs, 1796000000123);
      expect(
        await DriftBarcodeProvenanceStore(receiving.db).generatedAtMs(code),
        1796000000123,
      );
      expect(
        await DriftBarcodeProvenanceStore(
          receiving.db,
        ).resolve(code, 'scanned'),
        'generated',
      );
      expect(
        await receiving.db
            .customSelect('SELECT * FROM barcode_local_blocks')
            .get(),
        isEmpty,
      );
    },
  );
  test(
    'bootstrap admits explicit generated origin and defaults old rows to unknown',
    () async {
      final mapper = RecoveryBootstrapRowMapper(
        convert: (_, _, value) => value,
        lookup: (_, _) async => null,
      );
      final row = <String, Object?>{
        for (final key in recoveryColumns['product_variants']!.keys) key: null,
        'variant_id': 'v',
        'product_id': 'p',
        'barcode': serverBarcode(1),
        'barcode_source': 'generated',
      };
      final generated = (await mapper.map('product_variants', row)).single;
      expect(generated.values['barcode_source'], 'generated');
      expect(generated.values['barcode'], serverBarcode(1));
      row.remove('barcode_source');
      expect(
        (await mapper.map(
          'product_variants',
          row,
        )).single.values['barcode_source'],
        'unknown',
      );
      row['barcode'] = null;
      expect(
        (await mapper.map(
          'product_variants',
          row,
        )).single.values['barcode_source'],
        isNull,
      );
    },
  );
}
