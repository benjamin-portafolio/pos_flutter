import 'package:flutter/material.dart';
import 'package:pos_flutter/presentation/pages/gestion_inventario/carga_masiva/bulk_import_screen.dart';
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/barcodes/barcode_generation_service.dart';
import 'package:pos_flutter/application/barcodes/barcode_reservation_gateway.dart';
import 'package:pos_flutter/application/commands/articulos/crear_articulo_command.dart';
import 'package:pos_flutter/application/commands/articulos/crear_articulo_variante_command.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/config/app_config_store.dart';
import 'package:pos_flutter/application/export/articulo_catalog_export_service.dart';
import 'package:pos_flutter/application/import/articulo_catalog_import_service.dart';
import 'package:pos_flutter/application/import/articulo_csv_contract.dart';
import 'package:pos_flutter/application/import/articulo_import_batch_service.dart';
import 'package:pos_flutter/application/import/articulo_import_preparation_service.dart';
import 'package:pos_flutter/application/import/articulo_import_progreso.dart';
import 'package:pos_flutter/application/sync/device_wifi_connectivity.dart';
import 'package:pos_flutter/data/local/barcodes/barcode_consumption_fence.dart';
import 'package:pos_flutter/data/local/barcodes/drift_barcode_allocation_store.dart';
import 'package:pos_flutter/data/local/export/drift_articulo_catalog_export_service.dart';
import 'package:pos_flutter/data/local/import/articulo_import_csv.dart';
import 'package:pos_flutter/data/local/import/drift_articulo_import_catalog_reader.dart';
import 'package:pos_flutter/data/repositories/unidad_inventario_repository_impl.dart';
import 'package:pos_flutter/domain/articulos/barcode_source.dart';

import '../../support/product_supplier_harness.dart';

const _formats = [
  ArticuloCsvContract.columnasAnteriores,
  ArticuloCsvContract.columnasConIdsAnteriores,
  ArticuloCsvContract.columnasConOfertaAnteriores,
  ArticuloCsvContract.columnas,
  ArticuloCsvContract.columnasConVariantes,
  ArticuloCsvContract.columnasReposicion,
  ArticuloCsvContract.columnasSimplificadas,
];

Map<String, String> _row(String name, {String barcode = 'si'}) => {
  'nombre_articulo': name,
  'tipo_venta': 'unidad',
  'precio_venta': '10',
  'seguimiento_existencias': 'no',
  'codigo_barras': barcode,
  'version_csv': '2',
};

String _csv(
  List<Map<String, String>> rows, {
  List<String> columns = ArticuloCsvContract.columnasSimplificadas,
  String separator = ',',
}) =>
    '${columns.join(separator)}\n${rows.map((row) => columns.map((c) => row[c] ?? '').join(separator)).join('\n')}\n';

void main() {
  for (final mode in AppMode.values) {
    group(mode.name, () {
      late ProductSupplierHarness h;
      late Directory dir;
      late DriftBarcodeAllocationStore allocation;
      late _Wifi wifi;
      late _Remote remote;
      late BarcodeGenerationService generator;
      late ArticuloImportPreparationService preparation;
      late ArticuloImportBatchService batch;

      setUp(() async {
        h = ProductSupplierHarness(mode: mode);
        dir = await Directory.systemTemp.createTemp('csv-generation-');
        wifi = _Wifi();
        remote = _Remote(h.tracking.context.deviceId);
        allocation = DriftBarcodeAllocationStore(
          db: h.db,
          installationId: h.tracking.context.deviceId,
          fence: BarcodeConsumptionFence(File('${dir.path}/fence')),
        );
        generator = BarcodeGenerationService(
          config: h.tracking.config,
          store: allocation,
          remote: remote,
          connectivity: wifi,
        );
        preparation = ArticuloImportPreparationService(
          parser: const ArticuloImportCsv(),
          reader: DriftArticuloImportCatalogReader(h.db),
        );
        batch = ArticuloImportBatchService(
          productoCommandService: h.commands,
          unidadInventarioRepository: UnidadInventarioRepositoryImpl(
            unitDao: h.db.unitDao,
          ),
          barcodeGenerationService: generator,
        );
      });
      tearDown(() async {
        await generator.dispose();
        await wifi.changes.close();
        await h.dispose();
        await dir.delete(recursive: true);
      });

      Future<ArticuloImportProgreso> execute(ArticuloImportReporte report) =>
          batch.importar(
            report.productos,
            actualizaciones: report.productosConCambios,
            eliminaciones: report.eliminaciones,
            omitidos: report.productosSinCambios,
            onProgress: (_) {},
          );
      Future<int> issues() async =>
          (await h.db.customSelect('SELECT * FROM barcode_local_issues').get())
              .length;

      testWidgets(
        'recorrido real: revisar/cancelar no consume; confirmar genera una vez',
        (tester) async {
          tester.view.physicalSize = const Size(1000, 1400);
          tester.view.devicePixelRatio = 1;
          addTearDown(tester.view.resetPhysicalSize);
          addTearDown(tester.view.resetDevicePixelRatio);
          final content = _csv([
            {..._row('Nuevo'), 'nombre_variante': 'Chica'},
            {..._row('Nuevo'), 'nombre_variante': 'Grande'},
          ]);
          await tester.pumpWidget(
            MaterialApp(
              home: BulkImportScreen(
                preparationService: preparation,
                batchService: batch,
                pickFile: () async =>
                    (nombre: 'generar.csv', contenido: content),
              ),
            ),
          );
          Future<void> flush({bool completing = false}) async {
            for (var i = 0; i < (completing ? 100 : 10); i++) {
              await tester.pump(const Duration(milliseconds: 100));
              await tester.runAsync(
                () => Future<void>.delayed(const Duration(milliseconds: 20)),
              );
              if (completing &&
                  find.text('Carga finalizada').evaluate().isNotEmpty) {
                break;
              }
            }
            if (completing) {
              expect(
                find.text('Carga finalizada'),
                findsOneWidget,
                reason: 'La carga no terminó; solicitudes: ${remote.requests}',
              );
            }
            await tester.pumpAndSettle();
          }

          Future<void> tap(String key) async {
            await tester.scrollUntilVisible(find.byKey(Key(key)), 200);
            // Iniciar el callback en tiempo real permite el I/O nativo del
            // registro externo; las animaciones se avanzan con pump.
            await tester.runAsync(() async {
              await tester.tap(find.byKey(Key(key)));
            });
            await flush();
          }

          Future<void> noConsumption() async {
            expect(await tester.runAsync(issues), 0);
            expect(remote.requests, isEmpty);
            expect(wifi.checks, 0);
            expect(
              await tester.runAsync(() => h.db.select(h.db.events).get()),
              isEmpty,
            );
          }

          await tap('pick_bulk_import_file_button');
          await noConsumption();
          await tap('confirm_bulk_import_button');
          expect(find.byType(AlertDialog), findsOneWidget);
          expect(
            find.textContaining('Códigos por generar: 2 variantes válidas.'),
            findsWidgets,
          );
          await noConsumption();
          await tester.tap(find.byKey(const Key('cancel_bulk_import_dialog')));
          await flush();
          await noConsumption();
          await tap('confirm_bulk_import_button');
          final accept = tester
              .widget<FilledButton>(
                find.byKey(const Key('accept_bulk_import_dialog')),
              )
              .onPressed!;
          accept();
          accept(); // mismo callback: doble confirmación antes de reconstruir
          await flush(completing: true);
          expect(await tester.runAsync(issues), 2);
          final variants = (await tester.runAsync(
            () => h.db.select(h.db.productVariants).get(),
          ))!;
          expect(variants.map((v) => v.barcode).toSet(), hasLength(2));
          expect(variants.every((v) => v.barcodeSource == 'generated'), isTrue);
          expect(find.text('Carga finalizada'), findsOneWidget);
          final count = remote.requests.length;
          await tester.pumpWidget(
            MaterialApp(
              home: BulkImportScreen(
                preparationService: preparation,
                batchService: batch,
                pickFile: () async =>
                    (nombre: 'generar.csv', contenido: content),
              ),
            ),
          );
          await flush();
          expect(await tester.runAsync(issues), 2);
          expect(remote.requests, hasLength(count));
          await tester.pumpWidget(const SizedBox.shrink());
        },
      );

      for (var format = 0; format < _formats.length; format++) {
        for (final separator in [',', ';']) {
          test(
            'formato $format / $separator: normaliza intención sin consumo',
            () async {
              final content = _csv(
                [
                  _row('Nuevo', barcode: '  sI  '),
                  _row('Numérico', barcode: ' 001234 '),
                  _row('Vacío', barcode: '  '),
                ],
                columns: _formats[format],
                separator: separator,
              );
              for (var review = 0; review < 2; review++) {
                final report = await preparation.preparar(content);
                expect(report.errores, isEmpty);
                expect(report.codigosPorGenerar, 1);
                final variants = report.productos
                    .map((p) => p.variantes.single)
                    .toList();
                expect(variants.map((v) => v.codigoBarras), [
                  null,
                  '001234',
                  null,
                ]);
                expect(variants.map((v) => v.generarCodigoBarras), [
                  true,
                  false,
                  false,
                ]);
              }
              expect(await issues(), 0);
              expect(
                await h.db.customSelect('SELECT * FROM barcode_requests').get(),
                isEmpty,
              );
              expect(remote.requests, isEmpty);
              expect(wifi.checks, 0);
              expect(wifi.subscriptions, 0);
              expect(await h.db.select(h.db.events).get(), isEmpty);
            },
          );
        }
      }

      test(
        'altas multivariante, mixtas y excluidas; exporta códigos definitivos',
        () async {
          final report = await preparation.preparar(
            _csv([
              {..._row('Nuevo'), 'nombre_variante': 'Chica'},
              {..._row('Nuevo'), 'nombre_variante': 'Grande'},
              {
                ..._row('Nuevo'),
                'nombre_variante': 'Grande',
              }, // duplicada, excluida
              {..._row('Inválido'), 'precio_venta': '0'},
              _row('Numérico', barcode: '001234'),
              _row('Sin código', barcode: ''),
            ]),
          );
          expect(report.codigosPorGenerar, 2);
          expect(report.filasExcluidas, 2);
          final result = await execute(report);
          expect(result.productosCreados, 3);
          expect(result.lotesFallidos, isEmpty);
          final variants = await h.db.select(h.db.productVariants).get();
          final generated = variants
              .where((v) => v.barcodeSource == 'generated')
              .toList();
          expect(generated, hasLength(2));
          expect(generated.map((v) => v.barcode).toSet(), hasLength(2));
          expect(
            variants.singleWhere((v) => v.barcode == '001234').barcodeSource,
            'manual',
          );
          expect(variants.where((v) => v.barcode == null), hasLength(1));
          expect(await issues(), 2);
          final events = await h.db.select(h.db.events).get();
          expect(
            events.every((e) => !e.payload.contains('"barcode":"si"')),
            isTrue,
          );
          final generatedPayloads = [
            for (final e in events)
              for (final v
                  in ((jsonDecode(e.payload) as Map)['variants'] as List? ??
                      []))
                if (v['barcode_source'] == 'generated') v,
          ];
          expect(generatedPayloads, hasLength(2));
          expect(
            events.every(
              (e) =>
                  e.deliveryStatus ==
                  (mode == AppMode.standalone ? 'not_required' : 'pending'),
            ),
            isTrue,
          );
          final refs = await h.db.select(h.db.eventRefs).get();
          expect(refs.isEmpty, mode == AppMode.standalone);
          expect(h.appends.every((entry) => entry.refs.isNotEmpty), isTrue);
          if (mode == AppMode.standalone) {
            expect(remote.requests, isEmpty);
            expect(wifi.checks, 0);
            expect(wifi.subscriptions, 0);
          } else {
            expect(
              remote.requests.where((r) => r.kind == 'single'),
              hasLength(2),
            );
            expect(await allocation.remaining(), 100);
          }
          final exporter = DriftArticuloCatalogExportService(
            productoDao: h.db.productoDao,
            configStore: _ConfigStore(),
            directorio: () async => dir,
          );
          final file = await exporter.exportarCatalogo(
            ArticuloExportFiltro.sinFiltros,
          );
          final csv = await File(file.ruta).readAsString();
          expect(csv, isNot(contains(',si,')));
          for (final v in generated) {
            expect(csv, contains(v.barcode!));
          }
          final reimport = await preparation.preparar(csv);
          expect(reimport.errores, isEmpty);
          expect(reimport.productosSinCambios, hasLength(3));
          expect(reimport.codigosPorGenerar, 0);
        },
      );

      test('GENERAR deja de ser una intención válida y no consume', () async {
        final report = await preparation.preparar(
          _csv([_row('Nuevo', barcode: 'GENERAR')]),
        );
        expect(report.errores.any((e) => e.columna == 'codigo_barras'), isTrue);
        expect(report.codigosPorGenerar, 0);
        expect(report.productos, isEmpty);
        expect(await issues(), 0);
      });

      for (final action in ['eliminar_producto', 'eliminar_variante']) {
        test('rechaza si por línea en edición/retiro: $action', () async {
          await h.commands.crearArticulo(
            CrearArticuloCommand.conVariantes(
              nombre: 'Existente',
              variantes: const [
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
          final p = (await h.db.select(h.db.products).get()).single;
          final vs = await h.db.select(h.db.productVariants).get();
          final content = _csv([
            {
              ..._row('Existente', barcode: ' Si '),
              'product_id': p.id,
              'variant_id': vs[0].id,
              'nombre_variante': vs[0].name!,
              if (action.isNotEmpty) action: 'si',
            },
            {
              ..._row('Existente', barcode: ''),
              'product_id': p.id,
              'variant_id': vs[1].id,
              'nombre_variante': vs[1].name!,
            },
            _row('Nuevo'),
          ], columns: ArticuloCsvContract.columnasConVariantes);
          final report = await preparation.preparar(content);
          expect(
            report.errores.where(
              (e) => e.columna == 'codigo_barras' && e.linea == 2,
            ),
            hasLength(1),
          );
          expect(
            report.errores
                .firstWhere((e) => e.columna == 'codigo_barras')
                .motivo,
            contains('al eliminar'),
          );
          expect(report.productosConCambios, isEmpty);
          expect(report.productosSinCambios, isEmpty);
          expect(report.eliminaciones, isEmpty);
          expect(report.filasExcluidas, 2);
          expect(report.codigosPorGenerar, 1);
          expect((await execute(report)).productosCreados, 1);
          expect(await issues(), 1);
        });
      }

      for (final columns in _formats.skip(1)) {
        for (final previousBarcode in [null, '001']) {
          test(
            'formato ${columns.length}: genera para actualización ($previousBarcode) y alta',
            () async {
              await h.commands.crearArticulo(
                CrearArticuloCommand.conVariantes(
                  nombre: 'Existente',
                  variantes: [
                    CrearArticuloVarianteCommand(
                      nombre: null,
                      precioVenta: '10',
                      costoEstandar: null,
                      codigoBarras: previousBarcode,
                    ),
                  ],
                ),
              );
              final p = (await h.db.select(h.db.products).get()).single;
              final v = (await h.db.select(h.db.productVariants).get()).single;
              final report = await preparation.preparar(
                _csv([
                  {
                    ..._row('Existente', barcode: ' si '),
                    'product_id': p.id,
                    'variant_id': v.id,
                    'precio_venta': '10',
                  },
                  _row('Nuevo'),
                ], columns: columns),
              );
              expect(report.errores, isEmpty);
              expect(report.productosConCambios, hasLength(1));
              final result = await execute(report);
              expect(result.productosCreados, 1);
              expect(result.productosActualizados, 1);
              expect(report.codigosPorGenerar, 2);
              expect(await issues(), 2);
              final updated = (await h.db.select(h.db.productVariants).get())
                  .singleWhere((row) => row.id == v.id);
              expect(updated.barcode, isNot(previousBarcode));
              expect(updated.barcode, isNotNull);
              expect(updated.barcodeSource, 'generated');
              expect(
                (await h.tracking.products.snapshot(
                  p.id,
                )).variantes.single.precioVentaMenor,
                1000,
              );
            },
          );
        }
      }

      test(
        'rollback del lote conserva emisiones y no reutiliza códigos',
        () async {
          final report = await preparation.preparar(
            _csv([
              {
                ..._row('Con inventario'),
                'seguimiento_existencias': 'si',
                'existencias': '3',
              },
              _row('Segundo'),
            ]),
          );
          expect(report.errores, isEmpty);
          h.failAfterProductApply = true;
          final failed = await execute(report);
          expect(failed.productosFallidos, 2);
          expect(failed.detenido, isFalse); // solo la generación detiene
          for (final table in [
            'products',
            'product_variants',
            'events',
            'event_refs',
            'inventory_items',
            'inventory_movements',
            'inventory_balances',
            'barcode_local_claims',
          ]) {
            expect(
              await h.db.customSelect('SELECT * FROM $table').get(),
              isEmpty,
              reason: table,
            );
          }
          final consumed =
              (await h.db
                      .customSelect('SELECT barcode FROM barcode_local_issues')
                      .get())
                  .map((r) => r.read<String>('barcode'))
                  .toSet();
          expect(consumed, hasLength(2));
          h.failAfterProductApply = false;
          expect((await execute(report)).productosCreados, 2);
          final saved = await h.db.select(h.db.productVariants).get();
          expect(saved.any((v) => consumed.contains(v.barcode)), isFalse);
          expect(await issues(), 4);
        },
      );

      test(
        'fallo de generación conserva lote previo y detiene restantes',
        () async {
          final report = await preparation.preparar(
            _csv(List.generate(105, (i) => _row('Artículo $i'))),
          );
          await h.db.customStatement(
            "CREATE TRIGGER fail_csv_issue BEFORE INSERT ON barcode_local_issues WHEN (SELECT COUNT(*) FROM barcode_local_issues) = 51 BEGIN SELECT RAISE(ABORT, 'fallo de emisión'); END",
          );
          final advances = <ArticuloImportProgreso>[];
          final result = await batch.importar(
            report.productos,
            onProgress: advances.add,
          );
          expect(result.productosCreados, 50);
          expect(result.productosFallidos, 50);
          expect(result.productosPendientes, 5);
          expect(result.lotesProcesados, 2);
          expect(result.lotesTotales, 3);
          expect(result.detenido, isTrue);
          expect(result.terminado, isTrue);
          expect(advances.map((a) => a.productosCreados), [0, 50, 50]);
          expect(
            result.lotesFallidos.single.motivo,
            contains('fallo de emisión'),
          );
          expect(
            result.lotesFallidos.single.lineas,
            List.generate(50, (i) => i + 52),
          );
          expect(await h.db.select(h.db.products).get(), hasLength(50));
          expect(await issues(), 51);
          expect(
            h.appends.where((e) => e.event.eventType == 'producto_creado'),
            hasLength(50),
          );
        },
      );

      test(
        '500 filas generan códigos distintos; 501 se rechazan sin consumo',
        () async {
          final tooMany = await preparation.preparar(
            _csv(List.generate(501, (i) => _row('Artículo $i'))),
          );
          expect(tooMany.importable, isFalse);
          expect(tooMany.erroresEstructurales, isTrue);
          expect(await issues(), 0);
          final report = await preparation.preparar(
            _csv(List.generate(500, (i) => _row('Artículo $i'))),
          );
          expect(report.errores, isEmpty);
          expect(report.codigosPorGenerar, 500);
          final result = await execute(report);
          expect(result.productosCreados, 500);
          expect(result.lotesProcesados, 10);
          expect(result.lotesFallidos, isEmpty);
          final variants = await h.db.select(h.db.productVariants).get();
          expect(variants.map((v) => v.barcode).toSet(), hasLength(500));
          expect(await issues(), 500);
        },
      );

      if (mode == AppMode.serverSync) {
        test(
          'offline sin reserva detiene incluso altas manuales del mismo lote',
          () async {
            wifi.connected = false;
            final report = await preparation.preparar(
              _csv([_row('Manual', barcode: '001'), _row('Generado')]),
            );
            final result = await execute(report);
            expect(result.detenido, isTrue);
            expect(
              result.lotesFallidos.single.motivo,
              contains('No hay códigos offline disponibles'),
            );
            expect(await h.db.select(h.db.products).get(), isEmpty);
            expect(await issues(), 0);
            expect(remote.requests, isEmpty);
          },
        );
        test(
          'offline usa bloque existente sin HTTP y con códigos distintos',
          () async {
            await generator.generate(); // reserva anterior; fuera del CSV
            final calls = remote.requests.length;
            wifi.connected = false;
            final report = await preparation.preparar(
              _csv([_row('Uno'), _row('Dos')]),
            );
            expect((await execute(report)).productosCreados, 2);
            final variants = await h.db.select(h.db.productVariants).get();
            expect(variants.map((v) => v.barcode).toSet(), {
              serverBarcode(1, formatVersion: 2),
              serverBarcode(2, formatVersion: 2),
            });
            expect(remote.requests, hasLength(calls));
            expect(await allocation.remaining(), 98);
          },
        );
        test(
          'respuesta incierta detiene sin reserva alternativa ni fallback',
          () async {
            remote.loseSingle = 2;
            final report = await preparation.preparar(
              _csv([_row('Uno'), _row('Dos'), _row('Tres')]),
            );
            final result = await execute(report);
            expect(result.detenido, isTrue);
            expect(
              result.lotesFallidos.single.motivo,
              contains('respuesta incierta'),
            );
            expect(await h.db.select(h.db.products).get(), isEmpty);
            expect(await issues(), 1);
            expect(await allocation.remaining(), 100);
            final pending = await allocation.pendingRequest('single');
            expect(pending, remote.requests.last.id);
            expect(
              remote.requests.where((r) => r.kind == 'single'),
              hasLength(2),
            );
            await expectLater(generator.generate(), throwsStateError);
            expect(remote.requests, hasLength(3)); // bloque y dos singles
            wifi.changes.add(true);
            await Future<void>.delayed(Duration.zero);
            expect(
              await generator.generate(),
              serverBarcode(102, formatVersion: 2),
            );
            expect(remote.requests.last.id, pending);
            expect(
              remote.responses,
              hasLength(3),
            ); // mismo request, ninguna alternativa
            expect(await allocation.remaining(), 100);
          },
        );
      }
    });
  }
}

class _Wifi implements DeviceWifiConnectivity {
  bool connected = true;
  int checks = 0;
  int subscriptions = 0;
  final changes = StreamController<bool>.broadcast();
  @override
  Future<bool> isWifiConnected() async {
    checks++;
    return connected;
  }

  @override
  Stream<bool> get wifiConnectionChanges {
    subscriptions++;
    return changes.stream;
  }
}

class _Remote implements BarcodeReservationGateway {
  _Remote(this.installation);
  final String installation;
  int next = 1;
  int singles = 0;
  int? loseSingle;
  final requests = <({String id, String kind})>[];
  final responses = <String, Map<String, Object?>>{};
  @override
  Future<Map<String, Object?>> reserve(
    String requestId,
    String kind, {
    int formatVersion = 1,
  }) async {
    requests.add((id: requestId, kind: kind));
    final response = responses.putIfAbsent(requestId, () {
      final start = next;
      next += kind == 'block' ? barcodeBlockSize(formatVersion) : 1;
      return {
        'block_id': requestId,
        'installation_id': installation,
        'kind': kind,
        'format_version': formatVersion,
        'range_start': '$start',
        'range_end': '${next - 1}',
        if (kind == 'single')
          'barcode': serverBarcode(start, formatVersion: formatVersion),
      };
    });
    if (kind == 'single' && ++singles == loseSingle) {
      throw TimeoutException('respuesta incierta');
    }
    return response;
  }
}

class _ConfigStore implements AppConfigStore {
  @override
  Future<AppConfig> readConfig() async => AppConfig.initial;
  @override
  Future<void> saveConfig(AppConfig config) async {}
}
