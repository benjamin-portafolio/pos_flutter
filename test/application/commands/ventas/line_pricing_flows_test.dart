import 'dart:io';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/commands/ventas/cambio_precio_linea_intent.dart';
import 'package:pos_flutter/application/commands/ventas/cambiar_tarifa_venta_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/actualizar_producto_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/agregar_producto_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/eliminar_producto_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/limpiar_venta_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/confirmar_venta_command.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/sync/handlers/customer_loyalty_event_handler.dart';
import 'package:pos_flutter/application/sync/handlers/tarifa_venta_borrador_cambiada_event_handler.dart';
import 'package:pos_flutter/application/sync/models/sync_event.dart';
import 'package:pos_flutter/application/sync/payloads/cliente_venta_borrador_seleccionado_payload.dart';
import 'package:pos_flutter/application/sync/payloads/tarifa_venta_borrador_cambiada_payload.dart';
import 'package:pos_flutter/application/sync/payloads/sale_item_snapshot.dart';
import 'package:pos_flutter/application/sync/payloads/venta_confirmada_payload.dart';
import 'package:pos_flutter/application/sync/projections/sale_item_projection.dart';
import 'package:pos_flutter/data/local/drift/drift_customer_loyalty_store.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/domain/inventario/inventory_unit_ids.dart';
import '../../../support/line_pricing_harness.dart';

CambioPrecioLineaIntent priceIntent(Map<String, Object?> patch) =>
    CambioPrecioLineaIntent.fromJson({
      ...object(linePricingCase('C-set-manual')['command']),
      ...patch,
    });

void main() {
  for (final mode in AppMode.values) {
    group(mode.name, () {
      late LinePricingHarness h;
      setUp(() async {
        h = LinePricingHarness(mode);
        await h.catalog();
      });
      tearDown(() => h.close());
      for (final c in linePricingCases.where(
        (c) =>
            c['kind'] == 'toggle' &&
            !object(c['expected']).containsKey('error'),
      )) {
        test('handler tarifa ${c['id']} conserva filas y replay', () async {
          final p = TarifaVentaBorradorCambiadaPayload.fromJson(
            object(c['input']),
          );
          await h.seed(
            header: p.previousPricingContractVersion ?? 2,
            mode: p.previousMode,
          );
          await h.db.delete(h.db.saleItems).go();
          await (h.db.update(
            h.db.sales,
          )..where((t) => t.id.equals(h.saleId))).write(
            SalesCompanion(
              totalMinor: Value(p.previousTotalMinor),
              lastEventId: Value(p.expectedDraftEventId),
            ),
          );
          for (final l in p.lines) {
            await h.db.saleDao.saveItem(
              SaleItemProjection(
                id: l.id,
                active: true,
                version: 4,
                createdEventId: pricingId(51),
                lastEventId: pricingId(60),
                lastServerSequence: null,
                saleId: h.saleId,
                sortOrder: l.sortOrder,
                snapshot: l.before,
              ),
            );
          }
          final before = await h.db.select(h.db.saleItems).get();
          final command = CambiarTarifaVentaBorradorCommand(
            operationId: pricingId(80),
            saleId: h.saleId,
            expectedVersion: 7,
            expectedDraftEventId: p.expectedDraftEventId,
            expectedTotalMinor: p.previousTotalMinor,
            pricingMode: p.pricingMode,
          );
          final preview = await h.drafts.previewTarifa(command);
          expect(preview.toJson(), p.toJson());
          final result = await h.drafts.cambiarTarifa(command);
          expect(result!.toJson(), p.toJson());
          final after = await h.db.select(h.db.saleItems).get();
          for (var i = 0; i < before.length; i++) {
            final same = p.lines[i].before.sameConditions(p.lines[i].after);
            if (p.payloadVersion == 2 && same) {
              expect(after[i], before[i]);
            } else {
              expect(after[i].version, 5);
              expect(after[i].lastEventId, pricingId(80));
            }
          }
          final sale = (await h.db.saleDao.findById(h.saleId))!;
          expect(sale.version, 8);
          expect(sale.totalMinor, p.totalMinor);
          expect(sale.pricingContractVersion, p.pricingContractVersion ?? 2);
          final state = await h.state();
          final e = await h.event(pricingId(80));
          await TarifaVentaBorradorCambiadaEventHandler(h.db.saleDao).apply(e);
          expect(
            (await h.drafts.cambiarTarifa(command))!.toJson(),
            result.toJson(),
          );
          expect(await h.state(), state);
          await expectLater(
            TarifaVentaBorradorCambiadaEventHandler(h.db.saleDao).apply(
              e.copyWith(
                createdAtLocal: e.createdAtLocal.add(
                  const Duration(milliseconds: 1),
                ),
              ),
            ),
            throwsStateError,
          );
          final noOp = CambiarTarifaVentaBorradorCommand(
            operationId: pricingId(81),
            saleId: sale.id,
            expectedVersion: sale.version,
            expectedDraftEventId: sale.lastEventId,
            expectedTotalMinor: sale.totalMinor,
            pricingMode: sale.pricingMode!,
          );
          expect(await h.drafts.cambiarTarifa(noOp), isNull);
          expect(await h.state(), state);
        });
      }
      for (final selection in ['normal', 'offer', 'manual']) {
        test(
          'captura no acumula en $selection aun con igual importe',
          () async {
            final s = SaleItemSnapshot.fromJson({
              ...object(linePricingCase('V3-$selection')['input']),
              'unit_price_minor': selection == 'offer' ? 2000 : 2500,
            });
            await h.seed(
              snapshot: s,
              mode: selection == 'offer' ? 'offer' : 'normal',
            );
            await h.drafts.agregar(
              AgregarProductoBorradorCommand(variantId: h.variantId),
            );
            var items = await h.db.saleDao.items(h.saleId);
            expect(items, hasLength(2));
            expect(items.last.snapshot.priceSelection, 'inherit');
            expect(items.last.snapshot.unitPriceMinor, s.unitPriceMinor);
            await h.drafts.agregar(
              AgregarProductoBorradorCommand(variantId: h.variantId),
            );
            items = await h.db.saleDao.items(h.saleId);
            expect(items, hasLength(2));
            expect(items.first.snapshot.quantity, 2);
            expect(items.last.snapshot.quantity, 2);
          },
        );
      }
      for (final competing in [
        'cantidad',
        'cliente',
        'tarifa',
        'limpieza',
        'cobro',
      ]) {
        test('base de precio obsoleta tras $competing', () async {
          await h.seed(total: 6000);
          final i = priceIntent({});
          switch (competing) {
            case 'cantidad':
              await h.drafts.actualizarProducto(
                ActualizarProductoBorradorCommand(
                  saleItemId: h.itemId,
                  quantity: 3,
                ),
              );
            case 'cliente':
              await CustomerLoyaltyEventHandler(
                DriftCustomerLoyaltyStore(h.db),
                h.db.saleDao,
              ).apply(
                SyncEvent(
                  eventId: pricingId(82),
                  aggregateType:
                      ClienteVentaBorradorSeleccionadoPayload.aggregateType,
                  aggregateId: h.saleId,
                  eventType: ClienteVentaBorradorSeleccionadoPayload.eventType,
                  userId: h.context.userId,
                  deviceId: h.context.deviceId,
                  baseVersion: 7,
                  createdAtLocal: DateTime.now(),
                  deliveryStatus: 'not_required',
                  payload: ClienteVentaBorradorSeleccionadoPayload(
                    clienteId: null,
                  ).toJson(),
                ),
              );
            case 'tarifa':
              await h.drafts.cambiarTarifa(
                CambiarTarifaVentaBorradorCommand(
                  operationId: pricingId(82),
                  saleId: h.saleId,
                  expectedVersion: 7,
                  expectedDraftEventId: pricingId(60),
                  expectedTotalMinor: 6000,
                  pricingMode: 'offer',
                ),
              );
            case 'limpieza':
              await h.drafts.limpiar(
                LimpiarVentaBorradorCommand(saleId: h.saleId),
              );
            case 'cobro':
              await h.sales.confirmar(
                ConfirmarVentaCommand(
                  saleId: h.saleId,
                  expectedDraftEventId: pricingId(60),
                  expectedVersion: 7,
                  expectedTotalMinor: 6000,
                ),
              );
          }
          final before = await h.state();
          await expectLater(h.prices().cambiarPrecioLinea(i), throwsStateError);
          expect(await h.state(), before);
        });
      }
      for (final consumption in ['none', 'direct', 'recipe']) {
        test(
          'medida/manual/cantidad/confirmación conserva $consumption y half-up',
          () async {
            await (h.db.update(
              h.db.products,
            )..where((t) => t.id.equals(h.productId))).write(
              const ProductsCompanion(
                saleMode: Value('measured'),
                saleUnitId: Value(InventoryUnitIds.kilogram),
                priceReferenceQuantityAtomic: Value(1000),
              ),
            );
            if (consumption != 'none') {
              await h.db
                  .into(h.db.inventoryItems)
                  .insert(
                    InventoryItemsCompanion.insert(
                      id: pricingId(40),
                      defaultUnitId: InventoryUnitIds.kilogram,
                      name: 'Recurso',
                      createdEventId: Value(pricingId(41)),
                    ),
                  );
              await h.db
                  .into(h.db.inventoryBalances)
                  .insert(
                    InventoryBalancesCompanion.insert(
                      inventoryItemId: pricingId(40),
                      quantityOnHandAtomic: 10000,
                      quantityAvailableAtomic: 10000,
                      lastEventId: pricingId(41),
                    ),
                  );
              if (consumption == 'direct') {
                await (h.db.update(
                  h.db.productVariants,
                )..where((t) => t.id.equals(h.variantId))).write(
                  ProductVariantsCompanion(
                    inventoryItemId: Value(pricingId(40)),
                  ),
                );
              } else {
                await h.db
                    .into(h.db.recipeComponents)
                    .insert(
                      RecipeComponentsCompanion.insert(
                        variantId: h.variantId,
                        inventoryItemId: pricingId(40),
                        quantityAtomic: 1500,
                      ),
                    );
              }
            }
            final snapshot = SaleItemSnapshot.fromJson(
              {
                ...object(linePricingCase('V3-measured')['input']),
                'price_snapshot_version': 2,
                'price_selection': 'inherit',
                'effective_price_source': 'normal',
                'unit_price_minor': 2500,
                'measured_quantity_atomic': 333,
              }..remove('manual_price_metadata'),
            );
            await h.seed(snapshot: snapshot);
            final result = await h.prices().cambiarPrecioLinea(
              priceIntent({
                'expected_total_minor': snapshot.totalMinor,
                'unit_price_minor': 9555,
              }),
            );
            expect(result.totalMinor, 3182);
            var line = (await h.db.saleDao.items(h.saleId)).single;
            final evidence = line.snapshot.manualPriceMetadata;
            expect(line.snapshot.measuredQuantityAtomic, 333);
            expect(await h.db.select(h.db.inventoryMovements).get(), isEmpty);
            await h.drafts.actualizarProducto(
              ActualizarProductoBorradorCommand(
                saleItemId: h.itemId,
                measuredQuantity: '0.7',
              ),
            );
            line = (await h.db.saleDao.items(h.saleId)).single;
            expect(line.snapshot.measuredQuantityAtomic, 700);
            expect(line.snapshot.manualPriceMetadata, evidence);
            expect(line.snapshot.totalMinor, 6689);
            final s = (await h.db.saleDao.findById(h.saleId))!;
            final id = await h.sales.confirmar(
              ConfirmarVentaCommand(
                saleId: h.saleId,
                expectedDraftEventId: s.lastEventId!,
                expectedVersion: s.version,
                expectedTotalMinor: s.totalMinor,
              ),
            );
            final p = VentaConfirmadaPayload.fromJson(
              (await h.event(id)).payload,
            );
            expect(p.lines.single.snapshot.manualPriceMetadata, evidence);
            expect(p.lines.single.consumptionMode, consumption);
            expect(p.lines.single.consumptions.isEmpty, consumption == 'none');
            if (consumption != 'none') {
              expect(
                p.lines.single.consumptions.single.deltaAtomic,
                consumption == 'direct' ? -700 : -1050,
              );
            }
            expect(
              (await h.db.select(h.db.salePayments).get()).single.amountMinor,
              6689,
            );
          },
        );
      }
      test(
        'cantidad de inherit v3 sigue tarifa y no-op precio no promueve',
        () async {
          final s = SaleItemSnapshot.fromJson(
            object(linePricingCase('V3-inherit')['input']),
          );
          await h.seed(snapshot: s);
          await h.drafts.actualizarProducto(
            ActualizarProductoBorradorCommand(
              saleItemId: h.itemId,
              quantity: 3,
            ),
          );
          final sale = (await h.db.saleDao.findById(h.saleId))!;
          await h.drafts.cambiarTarifa(
            CambiarTarifaVentaBorradorCommand(
              operationId: pricingId(82),
              saleId: h.saleId,
              expectedVersion: sale.version,
              expectedDraftEventId: sale.lastEventId,
              expectedTotalMinor: sale.totalMinor,
              pricingMode: 'offer',
            ),
          );
          final line = (await h.db.saleDao.items(h.saleId)).single;
          expect(line.snapshot.quantity, 3);
          expect(line.snapshot.priceSelection, 'inherit');
          expect(line.snapshot.unitPriceMinor, 2000);
          expect(line.snapshot.manualPriceMetadata, isNull);
        },
      );
      test(
        'cabecera3 vacía tras eliminar; toggle; nueva captura v2; confirmar3',
        () async {
          await h.seed();
          await h.prices().cambiarPrecioLinea(
            priceIntent({'expected_total_minor': 5000}),
          );
          await h.drafts.eliminarProducto(
            EliminarProductoBorradorCommand(saleItemId: h.itemId),
          );
          var s = (await h.db.saleDao.findById(h.saleId))!;
          expect(s.pricingContractVersion, 3);
          await h.drafts.cambiarTarifa(
            CambiarTarifaVentaBorradorCommand(
              operationId: pricingId(82),
              saleId: h.saleId,
              expectedVersion: s.version,
              expectedDraftEventId: s.lastEventId,
              expectedTotalMinor: 0,
              pricingMode: 'offer',
            ),
          );
          expect(
            (await h.db.saleDao.findById(h.saleId))!.pricingContractVersion,
            3,
          );
          await h.drafts.agregar(
            AgregarProductoBorradorCommand(variantId: h.variantId),
          );
          s = (await h.db.saleDao.findById(h.saleId))!;
          final id = await h.sales.confirmar(
            ConfirmarVentaCommand(
              saleId: s.id,
              expectedDraftEventId: s.lastEventId!,
              expectedVersion: s.version,
              expectedTotalMinor: s.totalMinor,
            ),
          );
          expect(
            VentaConfirmadaPayload.fromJson(
              (await h.event(id)).payload,
            ).pricingContractVersion,
            3,
          );
        },
      );
      test(
        'cabecera3 confirma legado/v2/v3 conservando todas las formas',
        () async {
          await h.seed(total: 6000);
          await h.prices().cambiarPrecioLinea(priceIntent({}));
          final legacy = SaleItemSnapshot.fromJson(
            object(linePricingCase('LEGACY')['input']),
          );
          await h.db.saleDao.saveItem(
            SaleItemProjection(
              id: pricingId(91),
              active: true,
              version: 1,
              createdEventId: pricingId(51),
              lastEventId: pricingId(60),
              lastServerSequence: null,
              saleId: h.saleId,
              sortOrder: 2,
              snapshot: legacy,
            ),
          );
          final s = (await h.db.saleDao.findById(h.saleId))!;
          await (h.db.update(
            h.db.sales,
          )..where((t) => t.id.equals(s.id))).write(
            SalesCompanion(totalMinor: Value(s.totalMinor + legacy.totalMinor)),
          );
          final id = await h.sales.confirmar(
            ConfirmarVentaCommand(
              saleId: s.id,
              expectedDraftEventId: s.lastEventId!,
              expectedVersion: s.version,
              expectedTotalMinor: s.totalMinor + legacy.totalMinor,
            ),
          );
          final p = VentaConfirmadaPayload.fromJson(
            (await h.event(id)).payload,
          );
          expect(p.lines.map((l) => l.snapshot.priceSnapshotVersion), [
            3,
            2,
            null,
          ]);
          expect(p.pricingContractVersion, 3);
        },
      );
      test(
        'standalone no lee capacidades; producción cerrada bloquea nueva selección',
        () async {
          await h.seed(total: 6000);
          if (mode == AppMode.standalone) h.capabilities.throwOnRead = true;
          final before = await h.state();
          await expectLater(
            h.prices(enabled: false).cambiarPrecioLinea(priceIntent({})),
            throwsStateError,
          );
          expect(await h.state(), before);
          await h.prices().cambiarPrecioLinea(priceIntent({}));
          if (mode == AppMode.standalone) expect(h.capabilities.reads, 0);
        },
      );
    });
    test(
      'reapertura $mode mantiene selección, presencia y resultado original',
      () async {
        final dir = await Directory.systemTemp.createTemp('s3-pricing-mode-');
        addTearDown(() => dir.delete(recursive: true));
        final file = File('${dir.path}/isolated.sqlite');
        var h = LinePricingHarness(
          mode,
          database: AppDatabase.forTesting(NativeDatabase(file)),
        );
        await h.catalog();
        await h.seed(total: 6000);
        final result = await h.prices().cambiarPrecioLinea(priceIntent({}));
        await h.close();
        h = LinePricingHarness(
          mode,
          database: AppDatabase.forTesting(NativeDatabase(file)),
        );
        addTearDown(h.close);
        expect(
          (await h.repository.watchCurrentDraft().first)!
              .pricingContractVersion,
          3,
        );
        expect(
          (await h.db.saleDao.items(
            h.saleId,
          )).first.snapshot.consumptionConfigurationKeyPresent,
          isFalse,
        );
        expect(
          (await h.prices(enabled: false).cambiarPrecioLinea(priceIntent({})))
              .toJson(),
          result.toJson(),
        );
      },
    );
  }
}
