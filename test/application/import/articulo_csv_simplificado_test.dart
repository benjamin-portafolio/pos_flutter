import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/commands/articulos/crear_articulo_command.dart';
import 'package:pos_flutter/application/commands/articulos/crear_articulo_variante_command.dart';
import 'package:pos_flutter/application/commands/proveedores/crear_proveedor_command.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/edicion_masiva/cambio_explicito.dart';
import 'package:pos_flutter/application/import/articulo_catalog_import_service.dart';
import 'package:pos_flutter/application/import/articulo_csv_contract.dart';
import 'package:pos_flutter/application/import/articulo_import_batch_service.dart';
import 'package:pos_flutter/application/import/articulo_import_preparation_service.dart';
import 'package:pos_flutter/data/local/export/articulo_catalog_csv.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/import/articulo_import_csv.dart';
import 'package:pos_flutter/data/local/import/csv_records_parser.dart';
import 'package:pos_flutter/data/local/import/drift_articulo_import_catalog_reader.dart';
import 'package:pos_flutter/data/repositories/unidad_inventario_repository_impl.dart';
import 'package:pos_flutter/domain/articulos/proveedor_variante.dart';
import 'package:pos_flutter/domain/articulos/sale_configuration.dart';
import 'package:pos_flutter/domain/inventario/inventory_unit_ids.dart';
import 'package:pos_flutter/application/sync/projections/categoria_projection_store.dart';
import 'package:pos_flutter/domain/categorias/color_categoria.dart';
import 'package:pos_flutter/application/commands/inventario/inventory_command_service.dart';
import 'package:pos_flutter/application/commands/inventario/registrar_movimiento_inventario_command.dart';
import 'package:pos_flutter/domain/inventario/tipo_movimiento_inventario.dart';
import 'package:pos_flutter/application/sync/payloads/movimiento_inventario_registrado_payload.dart';

import '../../support/product_supplier_harness.dart';

String _csv(List<List<String>> rows, {String separator = ','}) => rows
    .map(
      (r) => r
          .map(
            (c) => c.contains(RegExp('[,;"\r\n]'))
                ? '"${c.replaceAll('"', '""')}"'
                : c,
          )
          .join(separator),
    )
    .join('\n');

void main() {
  for (final mode in AppMode.values) {
    group('CSV simplificado ${mode.name}', () {
      late ProductSupplierHarness h;
      late ArticuloImportPreparationService preparation;
      late ArticuloImportBatchService batch;
      late String supplier;
      late String other;
      setUp(() async {
        h = ProductSupplierHarness(mode: mode);
        supplier = await h.supplier('Distribuidora, "Norte"');
        other = await h.supplier('Alternativo');
        preparation = ArticuloImportPreparationService(
          parser: const ArticuloImportCsv(),
          reader: DriftArticuloImportCatalogReader(h.db),
        );
        batch = ArticuloImportBatchService(
          productoCommandService: h.commands,
          unidadInventarioRepository: UnidadInventarioRepositoryImpl(
            unitDao: h.db.unitDao,
          ),
        );
        await h.commands.crearArticulo(
          CrearArticuloCommand.conVariantes(
            nombre: 'Arroz',
            saleConfiguration: MeasuredSaleConfiguration(
              saleUnitId: InventoryUnitIds.gram,
              priceReferenceQuantityAtomic: 1,
            ),
            variantes: [
              CrearArticuloVarianteCommand.conProveedores(
                nombre: null,
                precioVenta: '10',
                costoEstandar: '5',
                offerPrice: const CambioExplicito.establecer('8'),
                inventoryUnitId: InventoryUnitIds.kilogram,
                initialStockQuantity: '2.5',
                minimumStock: const CambioExplicito.establecer('1'),
                currentSupplier: CambioExplicito.establecer(supplier),
                targetStock: const CambioExplicito.establecer('3.5'),
                proveedores: [
                  for (final id in [supplier, other])
                    ProveedorVariante(
                      proveedorId: id,
                      precioInformadoMenor: id == supplier ? 500 : 0,
                      fechaInformadaMs: 100,
                    ),
                ],
              ),
            ],
          ),
        );
      });
      tearDown(() => h.dispose());

      Future<List<List<String>>> rows() async => const CsvRecordsParser().parse(
        ArticuloCatalogCsv.catalogo(
          await h.db.productoDao.watchProductosListado().first,
        ),
        separator: ',',
      );
      Future<ArticuloImportReporte> review(Map<String, String> changes) async {
        final r = await rows();
        for (final c in changes.entries) {
          r[1][r.first.indexOf(c.key)] = c.value;
        }
        return preparation.preparar(_csv(r));
      }

      Future<void> apply(ArticuloImportReporte report) async {
        expect(report.errores, isEmpty);
        final result = await batch.importar(
          report.productos,
          actualizaciones: report.productosConCambios,
          eliminaciones: report.eliminaciones,
          omitidos: report.productosSinCambios,
          onProgress: (_) {},
        );
        expect(result.productosFallidos, 0);
      }

      test(
        'encabezado, oferta, nombres escapados y objetivo en kg con venta en g',
        () async {
          final r = await rows();
          expect(r.first, ArticuloCsvContract.columnasSimplificadas);
          expect(r[1].sublist(7, 10), ['10.00', '8.00', '5.00']);
          expect(r[1].sublist(11, 13), ['2.5', '3.5']);
          expect(r[1][14], 'Distribuidora, "Norte"');
          final before = await h.db.select(h.db.events).get();
          final report = await preparation.preparar(_csv(r, separator: ';'));
          await apply(report);
          expect(report.productosConCambios, isEmpty);
          expect(await h.db.select(h.db.events).get(), before);
        },
      );

      test(
        'nombre resuelto y decimal convertido; actualiza cotización principal y conserva saldo y mínimo',
        () async {
          final balances = await h.db.select(h.db.inventoryBalances).get();
          final relations = await h.db.select(h.db.variantSuppliers).get();
          await apply(
            await review({
              'proveedor_actual': ' alternativo ',
              'existencias_objetivo': '4.125',
              'precio_venta': '11',
              'precio_oferta': '9',
              'precio_coste': '6',
            }),
          );
          final v = (await h.db.select(h.db.productVariants).get()).single;
          expect(v.currentSupplierId, other);
          expect(v.targetStockAtomic, 4125);
          expect(v.salePriceMinor, 1100);
          expect(v.offerPriceMinor, 900);
          expect(v.standardCostMinor, 600);
          expect(v.minimumStockAtomic, 1000);
          expect(await h.db.select(h.db.inventoryBalances).get(), balances);
          final updatedRelations = await h.db
              .select(h.db.variantSuppliers)
              .get();
          expect(updatedRelations, hasLength(relations.length));
          final principal = updatedRelations.singleWhere(
            (r) => r.supplierId == other,
          );
          expect(principal.quotedPriceMinor, 600);
          expect(principal.quotedAtMs, greaterThan(100));
          expect(
            updatedRelations.singleWhere((r) => r.supplierId == supplier),
            relations.singleWhere((r) => r.supplierId == supplier),
          );
          expect((await review({})).productosConCambios, isEmpty);
          final events = await h.db.select(h.db.events).get();
          expect(
            events.every(
              (e) =>
                  e.deliveryStatus ==
                  (mode == AppMode.standalone ? 'not_required' : 'pending'),
            ),
            isTrue,
          );
          expect(
            (await h.db.select(h.db.eventRefs).get()).isEmpty,
            mode == AppMode.standalone,
          );
        },
      );

      test(
        'vacío conserva proveedor/objetivo; RETIRAR retira sin borrar relaciones',
        () async {
          await apply(
            await review({
              'proveedor_actual': '',
              'existencias_objetivo': '',
              'precio_venta': '12',
            }),
          );
          var v = (await h.db.select(h.db.productVariants).get()).single;
          expect(v.currentSupplierId, supplier);
          expect(v.targetStockAtomic, 3500);
          await apply(
            await review({
              'proveedor_actual': 'retirar',
              'existencias_objetivo': 'RETIRAR',
            }),
          );
          v = (await h.db.select(h.db.productVariants).get()).single;
          expect(v.currentSupplierId, isNull);
          expect(v.targetStockAtomic, isNull);
          expect(await h.db.select(h.db.variantSuppliers).get(), hasLength(2));
          await apply(
            await review({
              'existencias_objetivo': '0',
              'proveedor_actual': 'Alternativo',
            }),
          );
          v = (await h.db.select(h.db.productVariants).get()).single;
          expect(v.targetStockAtomic, 0);
          expect(v.currentSupplierId, other);
        },
      );

      test(
        'proveedor inexistente y nombre ambiguo rechazan sin escribir',
        () async {
          await h.supplier('Sin relación');
          await h.supplierCommands.crearProveedor(
            const CrearProveedorCommand(nombre: 'Alternativo'),
          );
          final before = await h.db.select(h.db.events).get();
          for (final name in ['Desconocido', 'Alternativo']) {
            final report = await review({'proveedor_actual': name});
            expect(report.errores, isNotEmpty, reason: name);
            expect(report.productosConCambios, isEmpty);
          }
          // Homónimos del proveedor actual nunca lo sustituyen por otro ID.
          await h.supplierCommands.crearProveedor(
            const CrearProveedorCommand(nombre: 'Distribuidora, "Norte"'),
          );
          final unchanged = await review({});
          expect(unchanged.errores, isEmpty);
          expect(unchanged.productosConCambios, isEmpty);
          expect(
            (await h.db.select(h.db.events).get()).length,
            before.length + 1,
          );
        },
      );

      test(
        'existencias establece saldo por diferencia, cero vacía y vacío conserva',
        () async {
          final product = (await h.db.select(h.db.products).get()).single;
          final v = (await h.db.select(h.db.productVariants).get()).single;
          final count =
              (await h.db.select(h.db.inventoryMovements).get()).length;
          await apply(await review({'existencias': '1.25'}));
          var balance = await h.tracking.inventory.findBalanceByItemId(
            v.inventoryItemId!,
          );
          expect(balance!.quantityOnHandAtomic, 1250);
          expect(balance.quantityAvailableAtomic, 1250);
          expect(
            (await h.db.select(h.db.products).get()).single.lastEventId,
            product.lastEventId,
          );
          final event = h.appends.last.event;
          expect(
            event.eventType,
            MovimientoInventarioRegistradoPayload.eventType,
          );
          expect(
            MovimientoInventarioRegistradoPayload.fromJson(
              event.payload,
            ).movement.quantityDeltaAtomic,
            -1250,
          );
          expect(
            (await h.db.select(h.db.inventoryMovements).get()).length,
            count + 1,
          );
          expect((await review({})).productosConCambios, isEmpty);
          await apply(await review({'existencias': '0'}));
          balance = await h.tracking.inventory.findBalanceByItemId(
            v.inventoryItemId!,
          );
          expect(balance!.quantityOnHandAtomic, 0);
          final before = await h.db.select(h.db.inventoryMovements).get();
          await apply(await review({'existencias': '', 'precio_venta': '11'}));
          expect(await h.db.select(h.db.inventoryMovements).get(), before);
          expect(
            (await h.db.select(h.db.eventRefs).get()).isEmpty,
            mode == AppMode.standalone,
          );
          expect(
            (await h.db.select(h.db.events).get()).every(
              (e) =>
                  e.deliveryStatus ==
                  (mode == AppMode.standalone ? 'not_required' : 'pending'),
            ),
            isTrue,
          );
        },
      );

      test(
        'saldo cambiado tras revisión rechaza y conserva el movimiento concurrente',
        () async {
          final report = await review({
            'existencias': '1',
            'precio_venta': '11',
          });
          final v = (await h.db.select(h.db.productVariants).get()).single;
          await InventoryCommandService(
            eventStore: h.events,
            commandContext: h.tracking.context,
            inventoryProjectionStore: h.tracking.inventory,
          ).registrarMovimiento(
            RegistrarMovimientoInventarioCommand(
              inventoryItemId: v.inventoryItemId!,
              movementType: TipoMovimientoInventario.manualAdjustment,
              quantityDeltaAtomic: -500,
              movementReason: 'Movimiento concurrente',
            ),
          );
          final events = await h.db.select(h.db.events).get();
          final result = await batch.importar(
            [],
            actualizaciones: report.productosConCambios,
            onProgress: (_) {},
          );
          expect(result.productosFallidos, 1);
          expect(result.lotesFallidos.single.motivo, contains('cambiaron'));
          expect(await h.db.select(h.db.events).get(), events);
          expect(
            (await h.tracking.inventory.findBalanceByItemId(
              v.inventoryItemId!,
            ))!.quantityOnHandAtomic,
            2000,
          );
          expect(
            (await h.db.select(h.db.productVariants).get())
                .single
                .salePriceMinor,
            1000,
          );
        },
      );

      test(
        'fallo comercial revierte también el ajuste de existencias ya aplicado',
        () async {
          final report = await review({
            'existencias': '1',
            'precio_venta': '11',
          });
          final balances = await h.db.select(h.db.inventoryBalances).get();
          final movements = await h.db.select(h.db.inventoryMovements).get();
          final events = await h.db.select(h.db.events).get();
          h.failAfterProductApply = true;
          final result = await batch.importar(
            [],
            actualizaciones: report.productosConCambios,
            onProgress: (_) {},
          );
          expect(result.productosFallidos, 1);
          expect(await h.db.select(h.db.inventoryBalances).get(), balances);
          expect(await h.db.select(h.db.inventoryMovements).get(), movements);
          expect(await h.db.select(h.db.events).get(), events);
        },
      );

      test('existencias inválidas rechazan sin crear movimientos', () async {
        final events = await h.db.select(h.db.events).get();
        for (final cantidad in ['-1', 'NaN', '1.0001', '9007199254740992']) {
          final report = await review({'existencias': cantidad});
          expect(report.errores.any((e) => e.columna == 'existencias'), isTrue);
          expect(report.productosConCambios, isEmpty);
        }
        expect(await h.db.select(h.db.events).get(), events);
      });

      test('cantidad inválida rechaza antes de guardar', () async {
        final before = await h.db.select(h.db.events).get();
        for (final qty in ['-1', 'NaN', '1.0001', '9007199254740992']) {
          final report = await review({'existencias_objetivo': qty});
          expect(
            report.errores.any((e) => e.columna == 'existencias_objetivo'),
            isTrue,
          );
          expect(report.productosConCambios, isEmpty);
        }
        expect(await h.db.select(h.db.events).get(), before);
      });

      test(
        'desactiva y recupera el mismo recurso y su unidad sin tocar saldos',
        () async {
          final before = (await h.db.select(h.db.productVariants).get()).single;
          final balances = await h.db.select(h.db.inventoryBalances).get();
          final movements = await h.db.select(h.db.inventoryMovements).get();
          await apply(await review({'seguimiento_existencias': 'no'}));
          var v = (await h.db.select(h.db.productVariants).get()).single;
          expect(v.inventoryItemId, isNull);
          expect(v.targetStockAtomic, 3500);
          await apply(
            await review({
              'seguimiento_existencias': 'si',
              'existencias_objetivo': '4.125',
              'existencias': '',
            }),
          );
          v = (await h.db.select(h.db.productVariants).get()).single;
          expect(v.inventoryItemId, before.inventoryItemId);
          expect(v.targetStockAtomic, 4125);
          expect(await h.db.select(h.db.inventoryItems).get(), hasLength(1));
          expect(await h.db.select(h.db.inventoryBalances).get(), balances);
          expect(await h.db.select(h.db.inventoryMovements).get(), movements);
          expect((await review({})).productosConCambios, isEmpty);
          await apply(await review({'seguimiento_existencias': 'no'}));
          await apply(
            await review({
              'seguimiento_existencias': 'si',
              'existencias': '1.125',
            }),
          );
          final recovered =
              (await h.db.select(h.db.productVariants).get()).single;
          expect(recovered.inventoryItemId, before.inventoryItemId);
          expect(
            (await h.tracking.inventory.findBalanceByItemId(
              recovered.inventoryItemId!,
            ))!.quantityOnHandAtomic,
            1125,
          );
        },
      );

      test(
        'activa seguimiento nuevo con objetivo y existencias iniciales',
        () async {
          await h.commands.crearArticulo(
            const CrearArticuloCommand.conVariantes(
              nombre: 'Sin seguimiento',
              variantes: [
                CrearArticuloVarianteCommand(
                  nombre: null,
                  precioVenta: '10',
                  costoEstandar: null,
                ),
              ],
            ),
          );
          final r = await rows();
          final row = r.skip(1).singleWhere((c) => c[3] == 'Sin seguimiento');
          row[10] = 'si';
          row[11] = '99';
          row[12] = '8';
          final report = await preparation.preparar(_csv([r.first, row]));
          await apply(report);
          final v = (await h.db.select(h.db.productVariants).get()).singleWhere(
            (v) => v.productId == row[0],
          );
          expect(v.inventoryItemId, isNotNull);
          expect(v.targetStockAtomic, 8);
          final item = (await h.db.select(h.db.inventoryItems).get())
              .singleWhere((i) => i.id == v.inventoryItemId);
          expect(item.defaultUnitId, InventoryUnitIds.piece);
          final balance = await h.tracking.tracking.balanceOf(item.id);
          expect(balance?.quantityOnHandAtomic, 99);
          expect(balance?.quantityAvailableAtomic, 99);
          final count = (await h.db.select(h.db.events).get()).length;
          final repeated = await preparation.preparar(_csv([r.first, row]));
          expect(repeated.productosConCambios, isEmpty);
          expect((await h.db.select(h.db.events).get()).length, count);
        },
      );

      test(
        'fallo de producto revierte recurso, objetivo, proveedor y coste juntos',
        () async {
          await h.commands.crearArticulo(
            const CrearArticuloCommand.conVariantes(
              nombre: 'Rollback CSV',
              variantes: [
                CrearArticuloVarianteCommand(
                  nombre: null,
                  precioVenta: '10',
                  costoEstandar: null,
                ),
              ],
            ),
          );
          final r = await rows();
          final row = r.skip(1).singleWhere((c) => c[3] == 'Rollback CSV');
          row[10] = 'si';
          row[12] = '8';
          row[14] = 'Alternativo';
          row[9] = '7';
          final report = await preparation.preparar(_csv([r.first, row]));
          expect(report.errores, isEmpty);
          final events = await h.db.select(h.db.events).get();
          final items = await h.db.select(h.db.inventoryItems).get();
          final balances = await h.db.select(h.db.inventoryBalances).get();
          final relations = await h.db.select(h.db.variantSuppliers).get();
          h.failAfterProductApply = true;
          final result = await batch.importar(
            [],
            actualizaciones: report.productosConCambios,
            onProgress: (_) {},
          );
          expect(result.productosFallidos, 1);
          expect(await h.db.select(h.db.events).get(), events);
          expect(await h.db.select(h.db.inventoryItems).get(), items);
          expect(await h.db.select(h.db.inventoryBalances).get(), balances);
          expect(await h.db.select(h.db.variantSuppliers).get(), relations);
          final v = (await h.db.select(h.db.productVariants).get()).singleWhere(
            (v) => v.productId == row[0],
          );
          expect(v.inventoryItemId, isNull);
          expect(v.currentSupplierId, isNull);
          expect(v.standardCostMinor, isNull);
        },
      );

      test(
        'asocia proveedor existente, lo selecciona y comparte el mismo coste',
        () async {
          final nuevo = await h.supplier('Nuevo asociado');
          await apply(
            await review({
              'proveedor_actual': 'Nuevo asociado',
              'precio_coste': '5',
            }),
          );
          var v = (await h.db.select(h.db.productVariants).get()).single;
          expect(v.currentSupplierId, nuevo);
          expect(v.standardCostMinor, 500);
          var relation = (await h.db.select(h.db.variantSuppliers).get())
              .singleWhere((s) => s.supplierId == nuevo);
          expect(relation.quotedPriceMinor, 500);
          expect(relation.quotedAtMs, greaterThan(100));
          // Cambiar proveedor con coste idéntico también actualiza su cotización.
          await apply(await review({'proveedor_actual': 'Alternativo'}));
          v = (await h.db.select(h.db.productVariants).get()).single;
          relation = (await h.db.select(h.db.variantSuppliers).get())
              .singleWhere((s) => s.supplierId == other);
          expect(v.currentSupplierId, other);
          expect(relation.quotedPriceMinor, v.standardCostMinor);
          expect((await review({})).productosConCambios, isEmpty);
        },
      );

      test(
        'proveedor con coste vacío usa su cotización; sin cotización pide coste',
        () async {
          await h.supplier('Sin cotización');
          final invalid = await review({
            'proveedor_actual': 'Sin cotización',
            'precio_coste': '',
          });
          expect(
            invalid.errores.any(
              (e) => e.motivo.contains('Indica precio_coste'),
            ),
            isTrue,
          );
          await apply(
            await review({
              'proveedor_actual': 'Alternativo',
              'precio_coste': '',
            }),
          );
          final v = (await h.db.select(h.db.productVariants).get()).single;
          expect(v.currentSupplierId, other);
          expect(v.standardCostMinor, 0);
        },
      );

      test(
        'mismo proveedor y coste repara cotización distinta sin cambiar identidad',
        () async {
          await (h.db.update(
            h.db.variantSuppliers,
          )..where((s) => s.supplierId.equals(supplier))).write(
            const VariantSuppliersCompanion(quotedPriceMinor: Value(200)),
          );
          final report = await review({});
          expect(report.productosConCambios, hasLength(1));
          await apply(report);
          final v = (await h.db.select(h.db.productVariants).get()).single;
          final relations = await h.db.select(h.db.variantSuppliers).get();
          expect(v.currentSupplierId, supplier);
          expect(v.standardCostMinor, 500);
          expect(
            relations
                .singleWhere((s) => s.supplierId == supplier)
                .quotedPriceMinor,
            500,
          );
          expect(
            relations
                .singleWhere((s) => s.supplierId == other)
                .quotedPriceMinor,
            0,
          );
          expect((await review({})).productosConCambios, isEmpty);
        },
      );

      test(
        'categoría existente se asigna y vacío retira sin cambiar proveedor',
        () async {
          const categoryId = 'f1000000-0000-4000-8000-000000000001';
          await h.tracking.categories.insert(
            const CategoriaProjection(
              id: categoryId,
              nombre: 'Dulces',
              color: ColorCategoria.amber,
              orden: 0,
              active: true,
              version: 1,
              createdEventId: null,
              lastEventId: null,
              lastServerSequence: 1,
            ),
          );
          await apply(await review({'categoria': ' dulces '}));
          expect(
            (await h.db.select(h.db.products).get()).single.categoryId,
            categoryId,
          );
          await apply(await review({'categoria': ''}));
          expect(
            (await h.db.select(h.db.products).get()).single.categoryId,
            isNull,
          );
          expect(
            (await h.db.select(h.db.productVariants).get())
                .single
                .currentSupplierId,
            supplier,
          );
        },
      );

      test(
        'retirar última variante elimina el producto e ignora datos comerciales',
        () async {
          final balances = await h.db.select(h.db.inventoryBalances).get();
          final report = await review({
            'eliminar_variante': 'si',
            'proveedor_actual': 'No existe',
            'existencias_objetivo': 'inválido',
            'seguimiento_existencias': 'no',
          });
          expect(report.eliminaciones, hasLength(1));
          expect(report.productosConCambios, isEmpty);
          await apply(report);
          expect(
            (await h.db.select(h.db.products).get()).single.active,
            isFalse,
          );
          expect(
            (await h.db.select(h.db.productVariants).get()).single.active,
            isFalse,
          );
          expect(await h.db.select(h.db.inventoryBalances).get(), balances);
        },
      );

      test(
        'unidad cambiada tras revisión impide aplicar el objetivo',
        () async {
          final report = await review({'existencias_objetivo': '4.5'});
          expect(report.errores, isEmpty);
          final item = (await h.db.select(h.db.inventoryItems).get()).single;
          await (h.db.update(
            h.db.inventoryItems,
          )..where((t) => t.id.equals(item.id))).write(
            const InventoryItemsCompanion(
              defaultUnitId: Value(InventoryUnitIds.gram),
            ),
          );
          final before = await h.db.select(h.db.events).get();
          final result = await batch.importar(
            [],
            actualizaciones: report.productosConCambios,
            onProgress: (_) {},
          );
          expect(result.productosFallidos, 1);
          expect(await h.db.select(h.db.events).get(), before);
          expect(
            (await h.db.select(h.db.productVariants).get())
                .single
                .targetStockAtomic,
            3500,
          );
        },
      );

      test(
        'plantilla válida permite altas y rechaza configuración sin variante existente',
        () async {
          final template = ArticuloCatalogCsv.plantilla();
          final report = await preparation.preparar(template);
          await apply(report);
          expect(report.productos, hasLength(4));
          expect(report.filasNuevas, 5);
          final r = const CsvRecordsParser().parse(template, separator: ',');
          r.removeRange(2, r.length);
          r[1][3] = 'Alta inválida';
          r[1][14] = 'Alternativo';
          r[1][12] = '5';
          final invalid = await preparation.preparar(_csv(r));
          expect(invalid.errores, isNotEmpty);
          expect(invalid.productos, isEmpty);
        },
      );

      test(
        'objetivo dormido sin unidad se conserva al editar datos comerciales',
        () async {
          final v = (await h.db.select(h.db.productVariants).get()).single;
          final state = await h.tracking.products.snapshot(v.productId);
          await h.commands.actualizarArticulo(
            productId: v.productId,
            baseEventId: (await h.tracking.products.findProductById(
              v.productId,
            ))!.lastEventId!,
            variantIds: [v.id],
            command: CrearArticuloCommand.conVariantes(
              nombre: state.nombre,
              saleConfiguration: state.saleConfiguration,
              variantes: const [
                CrearArticuloVarianteCommand(
                  nombre: null,
                  precioVenta: '10',
                  costoEstandar: '5',
                  offerPrice: CambioExplicito.establecer('8'),
                ),
              ],
            ),
          );
          final r = await rows();
          expect(r[1][12], '');
          await apply(await review({'precio_venta': '12'}));
          final dormant =
              (await h.db.select(h.db.productVariants).get()).single;
          expect(dormant.inventoryItemId, isNull);
          expect(dormant.targetStockAtomic, 3500);
          expect(dormant.currentSupplierId, supplier);
        },
      );

      test('eliminar_variante sigue disponible en el formato nuevo', () async {
        await h.commands.crearArticulo(
          const CrearArticuloCommand.conVariantes(
            nombre: 'Tallas',
            variantes: [
              CrearArticuloVarianteCommand(
                nombre: 'Chica',
                precioVenta: '10',
                costoEstandar: null,
              ),
              CrearArticuloVarianteCommand(
                nombre: 'Grande',
                precioVenta: '10',
                costoEstandar: null,
              ),
            ],
          ),
        );
        final r = await rows();
        final selected = r.skip(1).singleWhere((c) => c[6] == 'Chica');
        selected[15] = 'si';
        final report = await preparation.preparar(_csv([r.first, selected]));
        await apply(report);
        final v = await h.db.select(h.db.productVariants).get();
        expect(v.singleWhere((v) => v.name == 'Chica').active, isFalse);
        expect(v.singleWhere((v) => v.name == 'Grande').active, isTrue);
      });

      test(
        'rechaza columnas faltantes, repetidas o reordenadas sin interpretar datos',
        () async {
          final r = await rows();
          for (final header in [
            r.first.take(15).toList(),
            [...r.first, r.first.last],
            [r.first[1], r.first[0], ...r.first.skip(2)],
          ]) {
            final report = await preparation.preparar(_csv([header, r[1]]));
            expect(report.erroresEstructurales, isTrue);
            expect(report.productosConCambios, isEmpty);
          }
        },
      );

      test(
        'nombres reservados se exportan literales y no retiran la asignación',
        () async {
          await (h.db.update(h.db.suppliers)
                ..where((t) => t.id.equals(supplier)))
              .write(const SuppliersCompanion(name: Value('RETIRAR')));
          var r = await rows();
          expect(r[1][14], '=RETIRAR');
          expect(
            (await preparation.preparar(_csv(r))).productosConCambios,
            isEmpty,
          );
          await (h.db.update(h.db.suppliers)
                ..where((t) => t.id.equals(supplier)))
              .write(const SuppliersCompanion(name: Value('=Proveedor')));
          r = await rows();
          expect(r[1][14], '==Proveedor');
          final report = await preparation.preparar(_csv(r));
          expect(report.errores, isEmpty);
          expect(report.productosConCambios, isEmpty);
        },
      );
    });
  }
}
