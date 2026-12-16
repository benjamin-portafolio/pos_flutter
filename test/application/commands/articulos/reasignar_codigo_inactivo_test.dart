import 'dart:io';
import 'package:drift/drift.dart' show Variable;
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/commands/articulos/crear_articulo_command.dart';
import 'package:pos_flutter/application/commands/articulos/crear_articulo_variante_command.dart';
import 'package:pos_flutter/application/commands/articulos/asignar_codigo_barras_variante_command.dart';
import 'package:pos_flutter/data/local/barcodes/barcode_consumption_fence.dart';
import 'package:pos_flutter/data/local/barcodes/drift_barcode_allocation_store.dart';
import '../../../support/product_supplier_harness.dart';

void main() {
  for (final mode in AppMode.values) {
    for (final generated in [false, true]) {
      for (final create in [false, true]) {
        test(
          '${mode.name}: reasigna inactivo generated=$generated create=$create sin alterar historial',
          () async {
            final h = ProductSupplierHarness(mode: mode);
            final dir = await Directory.systemTemp.createTemp('reassign-code-');
            addTearDown(() async {
              await h.dispose();
              await dir.delete(recursive: true);
            });
            final code = generated
                ? await DriftBarcodeAllocationStore(
                    db: h.db,
                    installationId: 'tablet',
                    fence: BarcodeConsumptionFence(File('${dir.path}/fence')),
                  ).consumeStandalone()
                : '7501014650012';
            await h.commands.crearArticulo(
              CrearArticuloCommand.conVariantes(
                nombre: 'Plastilina',
                variantes: [
                  CrearArticuloVarianteCommand(
                    nombre: 'Mayoreo',
                    precioVenta: '18',
                    costoEstandar: null,
                    codigoBarras: code,
                    barcodeSource: generated ? 'generated' : 'scanned',
                  ),
                  const CrearArticuloVarianteCommand(
                    nombre: 'Menudeo',
                    precioVenta: '22',
                    costoEstandar: null,
                  ),
                ],
              ),
            );
            final sourceEvent = h.appends.last.event;
            final source = await h.tracking.products.snapshot(
              sourceEvent.aggregateId,
            );
            final oldId = source.variantes.first.id;
            await h.commands.actualizarArticulo(
              productId: sourceEvent.aggregateId,
              baseEventId: sourceEvent.eventId,
              command: CrearArticuloCommand.conVariantes(
                nombre: 'Plastilina',
                variantes: [
                  const CrearArticuloVarianteCommand(
                    nombre: 'Menudeo',
                    precioVenta: '22',
                    costoEstandar: null,
                  ),
                ],
              ),
              variantIds: [source.variantes.last.id],
            );
            final oldRow = (await h.db.select(h.db.productVariants).get())
                .singleWhere((v) => v.id == oldId);
            expect(oldRow.active, isFalse);
            final issuance = await h.db
                .customSelect('SELECT * FROM barcode_local_issues')
                .get();
            final historyBefore = await h.db.select(h.db.events).get();
            String targetId;
            if (create) {
              await h.commands.crearArticulo(
                CrearArticuloCommand.conVariantes(
                  nombre: 'Destino nuevo',
                  variantes: [
                    CrearArticuloVarianteCommand(
                      nombre: null,
                      precioVenta: '20',
                      costoEstandar: null,
                      codigoBarras: code,
                    ),
                  ],
                ),
              );
              targetId = (await h.tracking.products.snapshot(
                h.appends.last.event.aggregateId,
              )).variantes.single.id;
            } else {
              await h.commands.crearArticulo(
                CrearArticuloCommand.conVariantes(
                  nombre: 'Destino existente',
                  variantes: [
                    const CrearArticuloVarianteCommand(
                      nombre: 'Única',
                      precioVenta: '20',
                      costoEstandar: null,
                    ),
                  ],
                ),
              );
              final event = h.appends.last.event;
              final target = await h.tracking.products.snapshot(
                event.aggregateId,
              );
              targetId = target.variantes.single.id;
              h.failAfterProductApply = true;
              final count = (await h.db.select(h.db.events).get()).length;
              final command = AsignarCodigoBarrasVarianteCommand(
                productId: event.aggregateId,
                variantId: targetId,
                baseEventId: event.eventId,
                codigoBarras: code,
              );
              await expectLater(
                h.commands.asignarCodigoBarrasVariante(command),
                throwsStateError,
              );
              expect((await h.db.select(h.db.events).get()).length, count);
              expect(
                (await h.db
                    .customSelect(
                      'SELECT 1 FROM barcode_local_claims WHERE variant_id=?',
                      variables: [Variable(targetId)],
                    )
                    .get()),
                isEmpty,
              );
              h.failAfterProductApply = false;
              await h.commands.asignarCodigoBarrasVariante(command);
            }
            final event = h.appends.last.event;
            await h.db.transaction(() => h.tracking.processor.apply(event));
            expect(
              (await h.repository.buscarVariantesPorCodigoBarras(
                code,
              )).single.varianteId,
              targetId,
            );
            expect(
              (await h.db.select(h.db.productVariants).get()).singleWhere(
                (v) => v.id == oldId,
              ),
              oldRow,
            );
            final claims = await h.db
                .customSelect(
                  'SELECT variant_id FROM barcode_local_claims WHERE barcode=? ORDER BY variant_id',
                  variables: [Variable(code)],
                )
                .get();
            expect(claims.map((r) => r.read<String>('variant_id')).toSet(), {
              oldId,
              targetId,
            });
            expect(
              (await h.db
                      .customSelect('SELECT * FROM barcode_local_issues')
                      .get())
                  .map((r) => r.data),
              issuance.map((r) => r.data),
            );
            for (final oldEvent in historyBefore) {
              expect(
                await h.db.eventDao.obtenerEventoPorId(oldEvent.eventId),
                oldEvent,
              );
            }
            final saved = (await h.db.eventDao.obtenerEventoPorId(
              event.eventId,
            ))!;
            expect(
              saved.deliveryStatus,
              mode == AppMode.standalone ? 'not_required' : 'pending',
            );
            expect(
              (await h.db.select(h.db.eventRefs).get()).isEmpty,
              mode == AppMode.standalone,
            );
            final beforeConflict =
                (await h.db.select(h.db.events).get()).length;
            await expectLater(
              h.commands.crearArticulo(
                CrearArticuloCommand.conVariantes(
                  nombre: 'Colisión',
                  variantes: [
                    CrearArticuloVarianteCommand(
                      nombre: null,
                      precioVenta: '10',
                      costoEstandar: null,
                      codigoBarras: code,
                    ),
                  ],
                ),
              ),
              throwsA(anything),
            );
            expect(
              (await h.db.select(h.db.events).get()).length,
              beforeConflict,
            );
          },
        );
      }
    }
  }
}
