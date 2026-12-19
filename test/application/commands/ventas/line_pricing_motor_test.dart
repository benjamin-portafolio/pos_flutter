import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/commands/ventas/cambiar_precio_linea_venta_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/cambio_precio_linea_intent.dart';
import 'package:pos_flutter/application/commands/ventas/cambiar_tarifa_venta_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/actualizar_producto_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/agregar_producto_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/eliminar_producto_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/limpiar_venta_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/confirmar_venta_command.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/sync/handlers/precio_linea_venta_borrador_cambiado_event_handler.dart';
import 'package:pos_flutter/application/sync/local_event_store.dart';
import 'package:pos_flutter/application/sync/models/sync_event.dart';
import 'package:pos_flutter/application/sync/payloads/precio_linea_venta_borrador_cambiado_payload.dart';
import 'package:pos_flutter/application/sync/payloads/tarifa_venta_borrador_cambiada_payload.dart';
import 'package:pos_flutter/application/sync/payloads/venta_confirmada_payload.dart';
import 'package:pos_flutter/application/sync/payloads/sale_item_snapshot.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/domain/ventas/sale_status.dart';
import '../../../support/line_pricing_harness.dart';

CambioPrecioLineaIntent intent([String id = 'C-set-manual']) =>
    CambioPrecioLineaIntent.fromJson(object(linePricingCase(id)['command']));

void main() {
  for (final c in linePricingCases.where((c) => c['kind'] == 'reason')) {
    test('motivo en comando ${c['id']}', () {
      final j = {...intent().command.toJson(), 'reason': c['input']};
      if (object(c['expected']).containsKey('error')) {
        expect(
          () => CambiarPrecioLineaVentaBorradorCommand.fromJson(j),
          throwsA(anything),
        );
      } else {
        expect(
          CambiarPrecioLineaVentaBorradorCommand.fromJson(j).reason,
          object(c['expected'])['value'],
        );
      }
    });
  }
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
            c['kind'] == 'transition' &&
            !['C-mutates-quantity', 'C-offer-absent'].contains(c['id']),
      )) {
        test('fixture productivo ${c['id']}', () async {
          final b = object(c['base']);
          final original = c['applied_operation'] == null
              ? null
              : object(c['applied_operation']);
          if (original != null) {
            await h.seed(
              snapshot: SaleItemSnapshot.fromJson(object(c['before'])),
              total: 6000,
            );
            await h.prices().cambiarPrecioLinea(
              CambioPrecioLineaIntent.fromJson(object(original['command'])),
            );
            // La base ya se consumió; devolver siempre el resultado original.
            await (h.db.update(h.db.sales)..where((t) => t.id.equals(h.saleId)))
                .write(const SalesCompanion(version: Value(99)));
          } else {
            await h.seed(
              snapshot: SaleItemSnapshot.fromJson(object(b['snapshot'])),
              version: b['version'] as int,
              header: b['pricing_contract_version'] as int?,
              mode: b['pricing_mode'] as String,
              total: b['total_minor'] as int,
              lineId: b['sale_item_id'] as String,
              active: b['active'] as bool,
              lineActive: b['line_active'] as bool,
              status: SaleStatus.values.byName(b['status'] as String),
              user: b['user_id'] as String,
              device: b['device_id'] as String,
              lastEvent: b['last_event_id'] as String,
            );
            if (b['was_cleared'] == true) {
              await h.drafts.limpiar(
                LimpiarVentaBorradorCommand(saleId: h.saleId),
              );
            }
          }
          final before = await h.state();
          Future<Map<String, Object?>> run() async =>
              (await h.prices().cambiarPrecioLinea(
                CambioPrecioLineaIntent.fromJson(object(c['command'])),
              )).toJson();
          final expected = object(c['expected']);
          if (expected.containsKey('error')) {
            await expectLater(
              run(),
              c['id'] == 'C-legacy-recapture-required'
                  ? throwsA(
                      isA<StateError>().having(
                        (e) => e.message,
                        'mensaje',
                        contains('Recaptura explícita'),
                      ),
                    )
                  : throwsA(anything),
            );
            expect(await h.state(), before);
          } else {
            expect(await run(), expected['value']);
            final result = object(expected['value']);
            if (result['status'] == 'no_op' || original != null) {
              expect(await h.state(), before);
            } else {
              final saved = await h.db.saleDao.items(h.saleId);
              expect(
                saved.first.snapshot.toJson(),
                SaleItemSnapshot.fromJson(object(c['after'])).toJson(),
              );
              expect(saved.first.version, 5);
              expect(saved.first.sortOrder, 0);
              expect(saved.first.createdEventId, pricingId(51));
              if (saved.length > 1) expect(saved[1].version, 3);
              expect(await h.db.eventDao.obtenerEventosPendientes(), isEmpty);
              final refs = await h.db.select(h.db.eventRefs).get();
              expect(refs.length, mode == AppMode.standalone ? 0 : 2);
              expect(
                (await h.event(result['event_id'] as String)).deliveryStatus,
                'not_required',
              );
            }
          }
        });
      }
      test('C-offer-absent: snapshot S1 y base física con cabecera3', () async {
        final c = linePricingCase('C-offer-absent');
        await h.seed(
          snapshot: SaleItemSnapshot.fromJson(object(c['before'])),
          header: 3,
          total: 6000,
        );
        final before = await h.state();
        await expectLater(
          h.prices().cambiarPrecioLinea(
            CambioPrecioLineaIntent.fromJson(object(c['command'])),
          ),
          throwsStateError,
        );
        expect(await h.state(), before);
      });
      test(
        'before exacto distingue helper ausente/null y rechaza sin efectos',
        () async {
          await h.seed(total: 6000);
          final event = SyncEvent.fromJson(
            object(linePricingCase('E-C-set-manual')['input']),
          );
          final payload = object(jsonDecode(jsonEncode(event.payload)));
          (payload['before'] as Map)['consumption_configuration_key'] = null;
          (payload['after'] as Map)['consumption_configuration_key'] = null;
          final before = await h.state();
          await expectLater(
            h.events.appendAndApply(
              event.copyWith(payload: payload),
              refs: [
                LocalEventRef.affects(refType: 'sale', refId: h.saleId),
                LocalEventRef.affects(refType: 'sale_item', refId: h.itemId),
              ],
            ),
            throwsStateError,
          );
          expect(await h.state(), before);
        },
      );
      test(
        'precio inválido y overflow rechazan sin evento ni reservas',
        () async {
          await h.seed(total: 6000);
          final before = await h.state();
          for (final amount in [
            0,
            -1,
            SaleItemSnapshot.maxInteger + 1,
            '2300',
            2300.5,
            true,
            SaleItemSnapshot.maxInteger,
          ]) {
            await expectLater(
              Future(
                () => CambioPrecioLineaIntent.fromJson({
                  ...intent().toJson(),
                  'unit_price_minor': amount,
                }),
              ).then(h.prices().cambiarPrecioLinea),
              throwsA(anything),
            );
            expect(await h.state(), before);
          }
        },
      );
      for (final first in ['precio', 'cobro']) {
        test('carrera real $first primero: una sola base se consume', () async {
          await h.seed(total: 6000);
          Future<Object> price() => h
              .prices()
              .cambiarPrecioLinea(intent())
              .then<Object>((r) => r, onError: (Object e) => e);
          Future<Object> charge() => h.sales
              .confirmar(
                ConfirmarVentaCommand(
                  saleId: h.saleId,
                  expectedDraftEventId: pricingId(60),
                  expectedVersion: 7,
                  expectedTotalMinor: 6000,
                ),
              )
              .then<Object>((r) => r, onError: (Object e) => e);
          final results = await Future.wait(
            first == 'precio' ? [price(), charge()] : [charge(), price()],
          );
          expect(results.whereType<StateError>(), hasLength(1));
          expect(await h.db.select(h.db.events).get(), hasLength(1));
          final sale = (await h.db.saleDao.findById(h.saleId))!;
          if (sale.status == SaleStatus.confirmada) {
            expect(sale.totalMinor, 6000);
            expect(await h.db.select(h.db.salePayments).get(), hasLength(1));
          } else {
            expect(sale.totalMinor, 5600);
            expect(await h.db.select(h.db.salePayments).get(), isEmpty);
          }
        });
      }
      test(
        'C-mutates-quantity: rechaza after forjado en payload; comando conserva cantidad',
        () async {
          await h.seed(total: 6000);
          await h.prices().cambiarPrecioLinea(intent());
          final e = await h.event(intent().command.operationId);
          final j = object(jsonDecode(jsonEncode(e.payload)));
          j['after'] = linePricingCase('C-mutates-quantity')['after'];
          expect(
            () => PrecioLineaVentaBorradorCambiadoPayload.fromJson(j),
            throwsA(anything),
          );
          expect(
            (await h.db.saleDao.items(h.saleId)).first.snapshot.quantity,
            2,
          );
        },
      );
      for (final stage in [
        'events',
        'event_refs',
        'sales',
        'sale_items',
        'after_projection',
      ]) {
        test(
          'rollback completo al fallar $stage y retry con UUID original',
          () async {
            await h.seed(total: 6000);
            final before = await h.state();
            if (stage == 'after_projection') {
              h.failAfterProjection = true;
            } else {
              final verb = stage == 'sales'
                  ? 'UPDATE'
                  : stage == 'sale_items'
                  ? 'UPDATE'
                  : 'INSERT';
              await h.db.customStatement(
                "CREATE TEMP TRIGGER injected BEFORE $verb ON $stage BEGIN SELECT RAISE(ABORT,'injected'); END",
              );
            }
            if (stage == 'event_refs' && mode == AppMode.standalone) {
              // Prueba positiva: el trigger no se ejecuta porque no hay refs.
              await h.prices().cambiarPrecioLinea(intent());
            } else {
              await expectLater(
                h.prices().cambiarPrecioLinea(intent()),
                throwsA(anything),
              );
              expect(await h.state(), before);
              h.failAfterProjection = false;
              if (stage != 'after_projection') {
                await h.db.customStatement('DROP TRIGGER injected');
              }
              expect(
                (await h.prices().cambiarPrecioLinea(intent())).applied,
                isTrue,
              );
            }
          },
        );
      }
      test(
        'retry/replay completos; autor, fecha, base, selección y payload son identidad',
        () async {
          await h.seed(total: 6000);
          final first = await h.prices().cambiarPrecioLinea(intent());
          final e = await h.event(intent().command.operationId);
          final after = await h.state();
          await PrecioLineaVentaBorradorCambiadoEventHandler(
            h.db.saleDao,
          ).apply(
            e.copyWith(
              payload: Map.fromEntries(e.payload.entries.toList().reversed),
            ),
          );
          expect(
            (await h
                    .prices(enabled: false)
                    .cambiarPrecioLinea(
                      CambioPrecioLineaIntent.fromJson(intent().toJson()),
                    ))
                .toJson(),
            first.toJson(),
          );
          expect(await h.state(), after);
          for (final patch in [
            {'changed_at_ms': intent().changedAtMs + 1},
            {'expected_version': 6},
            {'expected_price_selection': 'normal'},
            {'reason': 'otro'},
            {'action': 'set_normal', 'unit_price_minor': null},
          ]) {
            await expectLater(
              Future(
                () => CambioPrecioLineaIntent.fromJson({
                  ...intent().toJson(),
                  ...patch,
                }),
              ).then((i) => h.prices().cambiarPrecioLinea(i)),
              throwsA(anything),
            );
          }
          for (final changed in [
            e.copyWith(
              createdAtLocal: e.createdAtLocal.add(
                const Duration(milliseconds: 1),
              ),
            ),
            e.copyWith(userId: 'otro'),
            e.copyWith(deviceId: 'otro'),
            e.copyWith(baseVersion: 6),
          ]) {
            await expectLater(
              PrecioLineaVentaBorradorCambiadoEventHandler(
                h.db.saleDao,
              ).apply(changed),
              throwsA(anything),
            );
          }
          expect(await h.state(), after);
        },
      );
      test(
        'no-op sin UUID reservado; retry base consumida stale_base',
        () async {
          await h.seed(total: 6000);
          final base = await h.state();
          expect(
            (await h.prices().cambiarPrecioLinea(
              intent('C-inherit-manual-same'),
            )).applied,
            isFalse,
          );
          expect(
            (await h.prices().cambiarPrecioLinea(
              intent('C-inherit-manual-same'),
            )).applied,
            isFalse,
          );
          expect(await h.state(), base);
          // Puede usarse ese UUID tras un no-op porque no se reservó en disco.
          await h.prices().cambiarPrecioLinea(intent());
          final stale = intent('C-inherit-manual-same').toJson()
            ..['operation_id'] = pricingId(81);
          await expectLater(
            h.prices().cambiarPrecioLinea(
              CambioPrecioLineaIntent.fromJson(stale),
            ),
            throwsStateError,
          );
        },
      );
      test(
        'dos precios concurrentes: solo una base gana; mismo intento recupera resultado',
        () async {
          await h.seed(total: 6000);
          final results = await Future.wait([
            for (final op in [70, 71])
              h
                  .prices()
                  .cambiarPrecioLinea(
                    CambioPrecioLineaIntent.fromJson({
                      ...intent().toJson(),
                      'operation_id': pricingId(op),
                    }),
                  )
                  .then<Object>((r) => r, onError: (Object e) => e),
          ]);
          expect(results.whereType<StateError>(), hasLength(1));
          expect(await h.db.select(h.db.events).get(), hasLength(1));
          final winner = (await h.db.select(h.db.events).get()).single.eventId;
          final retry = await Future.wait([
            for (var i = 0; i < 2; i++)
              h.prices().cambiarPrecioLinea(
                CambioPrecioLineaIntent.fromJson({
                  ...intent().toJson(),
                  'operation_id': winner,
                }),
              ),
          ]);
          expect(retry.first.toJson(), retry.last.toJson());
          expect(await h.db.select(h.db.events).get(), hasLength(1));
        },
      );
      test(
        'cantidad conserva evidencia; toggle conserva excepciones/fila; captura nueva hereda',
        () async {
          await h.seed(total: 6000);
          await h.prices().cambiarPrecioLinea(intent());
          final evidence = (await h.db.saleDao.items(
            h.saleId,
          )).first.snapshot.manualPriceMetadata;
          await h.drafts.actualizarProducto(
            ActualizarProductoBorradorCommand(
              saleItemId: h.itemId,
              quantity: 3,
            ),
          );
          final fixed = (await h.db.select(h.db.saleItems).get()).first;
          expect(
            (await h.db.saleDao.items(
              h.saleId,
            )).first.snapshot.manualPriceMetadata,
            evidence,
          );
          final s = (await h.db.saleDao.findById(h.saleId))!;
          final toggle = CambiarTarifaVentaBorradorCommand(
            operationId: pricingId(82),
            saleId: s.id,
            expectedVersion: s.version,
            expectedDraftEventId: s.lastEventId,
            expectedTotalMinor: s.totalMinor,
            pricingMode: 'offer',
          );
          final preview = await h.drafts.previewTarifa(toggle);
          expect(preview.preservedExceptionLines, 1);
          expect((await h.db.saleDao.findById(s.id))!.version, s.version);
          await h.drafts.cambiarTarifa(toggle);
          expect((await h.db.select(h.db.saleItems).get()).first, fixed);
          await h.drafts.agregar(
            AgregarProductoBorradorCommand(variantId: h.variantId),
          );
          final lines = await h.db.saleDao.items(s.id);
          expect(lines, hasLength(3));
          expect(lines.last.snapshot.priceSelection, 'inherit');
          expect(lines.last.snapshot.effectivePriceSource, 'offer');
          expect(lines.last.snapshot.unitPriceMinor, 2000);
          expect(
            (await h.repository.watchCurrentDraft().first)!
                .items
                .first
                .manualPriceMetadata,
            evidence,
          );
        },
      );
      test(
        'cabecera3 pegajosa tras eliminar última excepción y cobro mixto',
        () async {
          await h.seed(total: 6000);
          await h.prices().cambiarPrecioLinea(intent());
          await h.drafts.eliminarProducto(
            EliminarProductoBorradorCommand(saleItemId: h.itemId),
          );
          var s = (await h.db.saleDao.findById(h.saleId))!;
          expect(s.pricingContractVersion, 3);
          await h.drafts.agregar(
            AgregarProductoBorradorCommand(variantId: h.variantId),
          );
          s = (await h.db.saleDao.findById(h.saleId))!;
          final id = await h.sales.confirmar(
            ConfirmarVentaCommand(
              saleId: s.id,
              expectedDraftEventId: s.lastEventId!,
              expectedTotalMinor: s.totalMinor,
              expectedVersion: s.version,
            ),
          );
          final p = VentaConfirmadaPayload.fromJson(
            (await h.event(id)).payload,
          );
          expect(p.pricingContractVersion, 3);
          expect(
            p.lines.every((l) => l.snapshot.priceSnapshotVersion == 2),
            isTrue,
          );
        },
      );
      test(
        'confirmación v3 conserva manual, historia independiente y rechazo no deshace cobro',
        () async {
          await h.seed(total: 6000);
          await h.prices().cambiarPrecioLinea(intent());
          // Catálogo actual distinto: no recaptura ni costo ni alternativas.
          await (h.db.update(
            h.db.productVariants,
          )..where((t) => t.id.equals(h.variantId))).write(
            ProductVariantsCompanion(
              salePriceMinor: const Value(4000),
              lastEventId: Value(pricingId(6)),
            ),
          );
          final s = (await h.db.saleDao.findById(h.saleId))!;
          final snapshots = [
            for (final l in await h.db.saleDao.items(s.id)) l.snapshot.toJson(),
          ];
          await expectLater(
            h.sales.confirmar(
              ConfirmarVentaCommand(
                saleId: s.id,
                expectedDraftEventId: pricingId(60),
                expectedTotalMinor: 6000,
                expectedVersion: 7,
              ),
            ),
            throwsStateError,
          );
          final id = await h.sales.confirmar(
            ConfirmarVentaCommand(
              saleId: s.id,
              expectedDraftEventId: s.lastEventId!,
              expectedTotalMinor: s.totalMinor,
              expectedVersion: s.version,
            ),
          );
          final e = await h.event(id);
          final p = VentaConfirmadaPayload.fromJson(e.payload);
          expect(p.pricingContractVersion, 3);
          expect(p.lines.map((l) => l.snapshot.toJson()).toList(), snapshots);
          expect(p.lines.first.configurationEventId, pricingId(6));
          expect(
            p.lines.first.snapshot.priceConfigurationEventId,
            pricingId(5),
          );
          expect(
            p.dependencyEventIds,
            containsAll([pricingId(5), pricingId(6)]),
          );
          expect(
            p.dependencyEventIds,
            isNot(contains(intent().command.operationId)),
          );
          expect(
            p.lines.first.snapshot.manualPriceMetadata!.operationId,
            intent().command.operationId,
          );
          final paid = await h.state();
          await (h.db.update(
            h.db.events,
          )..where((t) => t.eventId.equals(id))).write(
            const EventsCompanion(
              deliveryStatus: Value('conflict'),
              rejectionReason: Value('test'),
            ),
          );
          expect(
            (await h.db.saleDao.findById(s.id))!.status,
            SaleStatus.confirmada,
          );
          expect(
            (await h.db.saleDao.items(
              s.id,
            )).map((l) => l.snapshot.toJson()).toList(),
            snapshots,
          );
          expect((await h.state())['sale_payments'], paid['sale_payments']);
        },
      );
    });
  }
  for (final c in linePricingCases.where((c) => c['kind'] == 'event')) {
    test('sobre/payload productivo ${c['id']}', () {
      void read() {
        final event = SyncEvent.fromJson(object(c['input']));
        final p = PrecioLineaVentaBorradorCambiadoPayload.fromJson(
          event.payload,
        );
        p.validateEvent(event);
        expect(p.toJson(), event.payload);
        expect(p.totalMinor, object(c['expected'])['value']);
      }

      if (object(c['expected']).containsKey('error')) {
        expect(read, throwsA(anything));
      } else {
        read();
      }
    });
  }
  for (final c in linePricingCases.where((c) => c['kind'] == 'toggle')) {
    test('tarifa productiva ${c['id']}', () {
      void read() {
        final p = TarifaVentaBorradorCambiadaPayload.fromJson(
          object(c['input']),
        );
        expect(p.toJson(), object(c['input']));
        expect({
          'amount_changed_lines': p.amountChangedLines,
          'source_only_changed_lines': p.sourceOnlyChangedLines,
          'without_offer_lines': p.withoutOfferLines,
          'preserved_exception_lines': p.preservedExceptionLines,
        }, object(c['expected'])['value']);
      }

      if (object(c['expected']).containsKey('error')) {
        expect(read, throwsA(anything));
      } else {
        read();
      }
    });
  }
  for (final c in linePricingCases.where((c) => c['kind'] == 'capability')) {
    test('disponibilidad productiva ${c['id']}', () async {
      final j = object(c['input']);
      final h = LinePricingHarness(
        j['mode'] == 'standalone' ? AppMode.standalone : AppMode.serverSync,
      );
      addTearDown(h.close);
      h.endpoint.updateFromInput(j['endpoint'] as String);
      h.capabilities.values[j['cached_endpoint'] as String] = List<String>.from(
        j['cached_capabilities'] as List,
      );
      if (j['mode'] == 'standalone') h.capabilities.throwOnRead = true;
      final policy = h.availability(
        enabled: j['edits_enabled'] as bool,
        readers: j['all_readers_accredited'] as bool,
        schema: j['local_reader_schema_ready'] as bool,
      );
      if (object(object(c['expected'])['value'])['may_create_selection'] ==
          true) {
        await policy.requireCompatible();
      } else {
        await expectLater(policy.requireCompatible(), throwsStateError);
      }
      if (j['mode'] == 'standalone') expect(h.capabilities.reads, 0);
    });
  }
  test(
    'reapertura en disco conserva evidencia y retry aplicado con gate cerrado',
    () async {
      final dir = await Directory.systemTemp.createTemp('s3-pricing-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/test.sqlite');
      var h = LinePricingHarness(
        AppMode.serverSync,
        database: AppDatabase.forTesting(NativeDatabase(file)),
      );
      await h.catalog();
      await h.seed(total: 6000);
      final result = await h.prices().cambiarPrecioLinea(intent());
      final expected = (await h.db.saleDao.items(
        h.saleId,
      )).first.snapshot.toJson();
      await h.close();
      h = LinePricingHarness(
        AppMode.serverSync,
        database: AppDatabase.forTesting(NativeDatabase(file)),
      );
      addTearDown(h.close);
      expect(
        (await h.db.saleDao.items(h.saleId)).first.snapshot.toJson(),
        expected,
      );
      expect(
        (await h
                .prices(enabled: false)
                .cambiarPrecioLinea(
                  CambioPrecioLineaIntent.fromJson(intent().toJson()),
                ))
            .toJson(),
        result.toJson(),
      );
    },
  );
  test(
    'refs exactas se validan en standalone antes de descartar persistencia',
    () async {
      final h = LinePricingHarness(AppMode.standalone);
      addTearDown(h.close);
      await h.catalog();
      await h.seed(total: 6000);
      await h.prices().cambiarPrecioLinea(intent());
      final event = await h.event(intent().command.operationId);
      await expectLater(
        h.events.appendAndApply(
          event.copyWith(eventId: pricingId(81)),
          refs: [LocalEventRef.affects(refType: 'sale', refId: h.saleId)],
        ),
        throwsA(anything),
      );
    },
  );
}
