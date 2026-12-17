import 'package:pos_flutter/data/local/drift/drift_variant_inventory_memory_store.dart';
import 'package:pos_flutter/application/sync/projections/categoria_projection_store.dart';
import 'package:pos_flutter/application/sync/pending_event_revalidator.dart';
import 'package:pos_flutter/application/sync/payloads/producto_actualizado_payload.dart';
import 'dart:convert';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pos_flutter/application/commands/inventario/crear_recurso_inventario_command.dart';
import 'package:pos_flutter/application/commands/inventario/editar_recurso_inventario_command.dart';
import 'package:pos_flutter/application/commands/inventario/inventory_command_service.dart';
import 'package:pos_flutter/application/commands/local_command_context.dart';
import 'package:pos_flutter/application/sync/categoria_conflict_projection_restorer.dart';
import 'package:pos_flutter/application/sync/categoria_eliminada_conflict_projection_restorer.dart';
import 'package:pos_flutter/application/sync/categoria_movida_conflict_projection_restorer.dart';
import 'package:pos_flutter/application/sync/event_processor.dart';
import 'package:pos_flutter/application/sync/handlers/categoria_event_handler.dart';
import 'package:pos_flutter/application/sync/handlers/categoria_event_registry.dart';
import 'package:pos_flutter/application/sync/handlers/espacio_event_handler.dart';
import 'package:pos_flutter/application/sync/handlers/espacio_event_registry.dart';
import 'package:pos_flutter/application/sync/handlers/inventory_event_handler.dart';
import 'package:pos_flutter/application/sync/handlers/inventory_event_registry.dart';
import 'package:pos_flutter/application/sync/handlers/producto_event_handler.dart';
import 'package:pos_flutter/application/sync/handlers/producto_event_registry.dart';
import 'package:pos_flutter/application/sync/local_event_store.dart';
import 'package:pos_flutter/application/sync/models/sync_event.dart';
import 'package:pos_flutter/application/sync/payloads/producto_creado_payload.dart';
import 'package:pos_flutter/application/sync/sync_conflict_projection_cleaner.dart';
import 'package:pos_flutter/application/sync/sync_endpoint_config.dart';
import 'package:pos_flutter/application/sync/sync_push_service.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/drift/drift_categoria_projection_store.dart';
import 'package:pos_flutter/data/local/drift/drift_espacio_projection_store.dart';
import 'package:pos_flutter/data/local/drift/drift_inventory_projection_store.dart';
import 'package:pos_flutter/data/local/drift/drift_local_event_store.dart';
import 'package:pos_flutter/data/local/drift/drift_producto_projection_store.dart';
import 'package:pos_flutter/data/local/drift/drift_sync_persistence.dart';
import 'package:pos_flutter/domain/inventario/inventory_unit_ids.dart';
import 'package:pos_flutter/domain/inventario/tipo_movimiento_inventario.dart';

void main() {
  late AppDatabase db;
  late CategoriaDao categoriaDao;
  late EspacioDao espacioDao;
  late EventDao eventDao;
  late EventRefDao eventRefDao;
  late ProductoDao productoDao;
  late SyncCheckpointDao checkpointDao;
  late DriftSyncPersistence syncPersistence;
  late DriftCategoriaProjectionStore categoriaProjectionStore;
  late DriftEspacioProjectionStore espacioProjectionStore;
  late DriftProductoProjectionStore productoProjectionStore;
  late DriftInventoryProjectionStore inventoryProjectionStore;
  late DriftLocalEventStore localEventStore;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    categoriaDao = CategoriaDao(db);
    espacioDao = EspacioDao(db);
    eventDao = EventDao(db);
    eventRefDao = EventRefDao(db);
    productoDao = ProductoDao(db);
    checkpointDao = SyncCheckpointDao(db);
    syncPersistence = DriftSyncPersistence(
      db: db,
      eventDao: eventDao,
      eventRefDao: eventRefDao,
      syncCheckpointDao: checkpointDao,
    );
    espacioProjectionStore = DriftEspacioProjectionStore(
      espacioDao: espacioDao,
    );
    categoriaProjectionStore = DriftCategoriaProjectionStore(
      categoriaDao: categoriaDao,
    );
    productoProjectionStore = DriftProductoProjectionStore(
      productoDao: productoDao,
    );
    inventoryProjectionStore = DriftInventoryProjectionStore(
      inventoryDao: InventoryDao(db),
      unitDao: UnitDao(db),
    );
    localEventStore = DriftLocalEventStore(
      db: db,
      eventDao: eventDao,
      eventRefDao: eventRefDao,
      eventProcessor: EventProcessor(
        handlers: {
          ...espacioEventHandlers(EspacioEventHandler(espacioProjectionStore)),
          ...categoriaEventHandlers(
            CategoriaEventHandler(categoriaProjectionStore),
          ),
          ...productoEventHandlers(
            ProductoEventHandler(
              productoProjectionStore,
              variantInventoryMemoryStore: DriftVariantInventoryMemoryStore(
                dao: VariantInventoryMemoryDao(db),
              ),
            ),
          ),
          ...inventoryEventHandlers(
            InventoryEventHandler(inventoryProjectionStore),
          ),
        },
      ),
    );
  });

  tearDown(() async {
    await db.close();
  });

  for (final failRestoration in [false, true]) {
    test(
      'revalidación entre agregados restaura en orden inverso y conserva atomicidad: $failRestoration',
      () async {
        final categoryEvent = _localCategoriaCreada();
        final productEvent = _localProductoCreado();
        await localEventStore.appendAndApply(
          categoryEvent,
          refs: const [
            LocalEventRef.affects(refType: 'category', refId: 'category_1'),
          ],
        );
        await localEventStore.appendAndApply(
          productEvent,
          refs: const [
            LocalEventRef.affects(refType: 'product', refId: 'product_1'),
            LocalEventRef.uses(refType: 'category', refId: 'category_1'),
          ],
        );
        final category = (await categoriaProjectionStore.findById(
          'category_1',
        ))!;
        // Simula el estado oficial que invalida el alta local de la categoría.
        await categoriaProjectionStore.update(
          CategoriaProjection(
            id: category.id,
            nombre: category.nombre,
            color: category.color,
            orden: category.orden,
            active: true,
            version: category.version,
            createdEventId: 'official_category_event',
            lastEventId: 'official_category_event',
            lastServerSequence: 10,
          ),
        );
        final restored = <String>[];
        final revalidator = PendingEventRevalidator(
          syncPersistence: syncPersistence,
          syncedEventHistory: syncPersistence,
          espacioProjectionStore: espacioProjectionStore,
          categoriaProjectionStore: _RecordingCategoryRestoration(
            categoriaDao,
            restored,
            fail: failRestoration,
          ),
          productoProjectionStore: _RecordingProductRestoration(
            productoDao,
            restored,
          ),
          categoriaConflictProjectionRestorer:
              CategoriaConflictProjectionRestorer(categoriaProjectionStore),
          categoriaMovidaConflictProjectionRestorer:
              CategoriaMovidaConflictProjectionRestorer(
                categoriaProjectionStore,
              ),
        );

        if (failRestoration) {
          await expectLater(
            revalidator.revalidatePendingEvents(),
            throwsStateError,
          );
          expect(
            await productoProjectionStore.findProductById('product_1'),
            isNotNull,
          );
        } else {
          final report = await revalidator.revalidatePendingEvents();
          expect(report.checked, 2);
          expect(report.conflicts, 2);
          expect(
            await productoProjectionStore.findProductById('product_1'),
            isNull,
          );
          expect(
            (await syncPersistence.eventById(
              productEvent.eventId,
            ))!.rejectionReason,
            contains('depende de una categoría'),
          );
        }
        expect(restored, [productEvent.eventId, categoryEvent.eventId]);
        for (final eventId in [categoryEvent.eventId, productEvent.eventId]) {
          expect(
            (await syncPersistence.eventById(eventId))!.deliveryStatus,
            failRestoration ? 'pending' : 'conflict',
          );
        }
        expect(
          (await categoriaProjectionStore.findById(
            'category_1',
          ))!.createdEventId,
          'official_category_event',
        );
      },
    );
  }

  for (final (remoteStatus, originalStatus, expectedStatus) in const [
    ('accepted', null, 'delivered'),
    ('duplicate', null, 'delivered'),
    ('duplicate', 'synced', 'delivered'),
    ('duplicate', 'delivered', 'delivered'),
    ('duplicate', 'rejected', 'rejected'),
    ('duplicate', 'pending', 'pending'),
    ('rejected', null, 'rejected'),
    ('conflict', null, 'conflict'),
    ('unknown', null, 'pending'),
  ]) {
    test(
      'push conserva estado y referencias para $remoteStatus/$originalStatus',
      () async {
        final event = _localEspacioEvent();
        await localEventStore.appendAndApply(
          event,
          refs: const [
            LocalEventRef.affects(refType: 'espacio', refId: 'local_space_1'),
          ],
        );
        final service = SyncPushService(
          syncPersistence: syncPersistence,
          endpointConfig: SyncEndpointConfig(
            initialBaseUrl: 'http://localhost:3000',
          ),
          conflictProjectionCleaner: SyncConflictProjectionCleaner(
            espacioProjectionStore: espacioProjectionStore,
            categoriaProjectionStore: categoriaProjectionStore,
            categoriaConflictProjectionRestorer:
                CategoriaConflictProjectionRestorer(categoriaProjectionStore),
            categoriaMovidaConflictProjectionRestorer:
                CategoriaMovidaConflictProjectionRestorer(
                  categoriaProjectionStore,
                ),
          ),
          client: MockClient(
            (_) async => http.Response(
              jsonEncode({
                'results': [
                  {
                    'event_id': event.eventId,
                    'status': remoteStatus,
                    'original_sync_status': ?originalStatus,
                    'server_sequence': 13,
                  },
                ],
              }),
              200,
            ),
          ),
        );
        final report = await service.pushPendingEvents();
        final stored = (await syncPersistence.eventById(event.eventId))!;
        expect(stored.deliveryStatus, expectedStatus);
        expect(
          stored.serverSequence,
          expectedStatus == 'pending' ? isNull : 13,
        );
        final ref = (await db.select(db.eventRefs).get()).single;
        expect(
          ref.source,
          expectedStatus == 'pending' ? 'local_pending' : 'server',
        );
        expect(ref.serverSequence, expectedStatus == 'pending' ? isNull : 13);
        expect(report.total, 1);
        expect(report.synced, expectedStatus == 'delivered' ? 1 : 0);
        expect(report.rejected, expectedStatus == 'rejected' ? 1 : 0);
        expect(report.conflicts, expectedStatus == 'conflict' ? 1 : 0);
        expect(report.pending, expectedStatus == 'pending' ? 1 : 0);
        expect(
          await espacioProjectionStore.findById(event.aggregateId),
          expectedStatus == 'conflict' ? isNull : isNotNull,
        );
      },
    );
  }

  for (final deleting in [false, true]) {
    for (final reject in [false, true]) {
      test(
        'producto actualizado (borrado=$deleting) espera su base y propaga conflicto: $reject',
        () async {
          final creation = SyncEvent(
            eventId: 'create_product',
            aggregateType: 'product',
            aggregateId: 'product',
            eventType: ProductoCreadoPayload.eventType,
            deviceId: 'device',
            userId: 'user',
            baseVersion: 1,
            createdAtLocal: DateTime(2026),
            payload: ProductoCreadoPayload.simple(
              nombre: 'Café',
              categoriaId: null,
              varianteId: '00000000-0000-4000-8000-000000000001',
              precioVentaMenor: 1000,
            ).toJson(),
          );
          const refs = [
            LocalEventRef.affects(refType: 'product', refId: 'product'),
          ];
          await localEventStore.appendAndApply(creation, refs: refs);
          final before = await productoProjectionStore.snapshot('product');
          final after = ProductoCreadoPayload.simple(
            nombre: 'Nuevo',
            categoriaId: null,
            varianteId: before.variantes.single.id,
            precioVentaMenor: 2000,
          );
          final update = creation.copyWith(
            eventId: 'update_product',
            eventType: ProductoActualizadoPayload.eventType,
            payload: ProductoActualizadoPayload(
              baseEventId: creation.eventId,
              before: before,
              after: deleting ? before : after,
              deleteProduct: deleting,
            ).toJson(),
          );
          await localEventStore.appendAndApply(update, refs: refs);
          final revalidator = PendingEventRevalidator(
            syncPersistence: syncPersistence,
            syncedEventHistory: syncPersistence,
            espacioProjectionStore: espacioProjectionStore,
            categoriaProjectionStore: categoriaProjectionStore,
            productoProjectionStore: productoProjectionStore,
            categoriaConflictProjectionRestorer:
                CategoriaConflictProjectionRestorer(categoriaProjectionStore),
            categoriaMovidaConflictProjectionRestorer:
                CategoriaMovidaConflictProjectionRestorer(
                  categoriaProjectionStore,
                ),
          );
          await revalidator.revalidatePendingEvents();
          expect((await syncPersistence.pendingEvents()).length, 2);
          var calls = 0;
          final service = SyncPushService(
            syncPersistence: syncPersistence,
            endpointConfig: SyncEndpointConfig(
              initialBaseUrl: 'http://localhost:3000',
            ),
            conflictProjectionCleaner: SyncConflictProjectionCleaner(
              espacioProjectionStore: espacioProjectionStore,
              categoriaProjectionStore: categoriaProjectionStore,
              productoProjectionStore: productoProjectionStore,
              categoriaConflictProjectionRestorer:
                  CategoriaConflictProjectionRestorer(categoriaProjectionStore),
              categoriaMovidaConflictProjectionRestorer:
                  CategoriaMovidaConflictProjectionRestorer(
                    categoriaProjectionStore,
                  ),
            ),
            client: MockClient((request) async {
              final body = jsonDecode(request.body) as Map<String, dynamic>;
              final events = body['events'] as List;
              expect(events, hasLength(1));
              expect(
                events.single['event_id'],
                calls++ == 0 ? creation.eventId : update.eventId,
              );
              return http.Response(
                jsonEncode({
                  'results': [
                    {
                      'event_id': events.single['event_id'],
                      'status': reject ? 'conflict' : 'accepted',
                      'server_sequence': calls,
                      'created_at_server': '2026-01-01T00:00:00.000Z',
                    },
                  ],
                }),
                200,
              );
            }),
          );
          await service.pushPendingEvents();
          expect(
            (await syncPersistence.eventById(update.eventId))!.deliveryStatus,
            reject ? 'conflict' : 'pending',
          );
          if (reject) {
            expect(
              await productoProjectionStore.findProductById('product'),
              isNull,
            );
          } else {
            await service.pushPendingEvents();
            expect(
              (await syncPersistence.eventById(update.eventId))!.deliveryStatus,
              'delivered',
            );
            final product = await productoProjectionStore.findProductById(
              'product',
            );
            if (deleting) {
              expect(product?.active, isFalse);
              expect(await db.select(db.productUpdateUndo).get(), isEmpty);
            } else {
              expect(product!.nombre, 'Nuevo');
            }
          }
        },
      );
    }
  }

  test(
    'un fallo pendiente permite enviar independientes y conserva dependientes',
    () async {
      for (final event in [
        _localCategoriaCreada(),
        _localProductoCreado(),
        _localEspacioEvent(),
      ]) {
        await localEventStore.appendAndApply(
          event,
          refs: [
            LocalEventRef.affects(
              refType: event.aggregateType,
              refId: event.aggregateId,
            ),
            if (event.aggregateType == 'product')
              const LocalEventRef.uses(
                refType: 'category',
                refId: 'category_1',
              ),
          ],
        );
      }
      final service = SyncPushService(
        syncPersistence: syncPersistence,
        endpointConfig: SyncEndpointConfig(
          initialBaseUrl: 'http://localhost:3000',
        ),
        conflictProjectionCleaner: SyncConflictProjectionCleaner(
          espacioProjectionStore: espacioProjectionStore,
          categoriaProjectionStore: categoriaProjectionStore,
          productoProjectionStore: productoProjectionStore,
          categoriaConflictProjectionRestorer:
              CategoriaConflictProjectionRestorer(categoriaProjectionStore),
          categoriaMovidaConflictProjectionRestorer:
              CategoriaMovidaConflictProjectionRestorer(
                categoriaProjectionStore,
              ),
        ),
        client: MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, dynamic>;
          expect((body['events'] as List).map((e) => e['event_id']), [
            'local_category_created',
            'local_event_1',
          ]);
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'event_id': 'local_category_created',
                  'status': 'pending',
                  'reason': 'Error interno; se conserva pendiente.',
                },
                {
                  'event_id': 'local_event_1',
                  'status': 'accepted',
                  'server_sequence': 50,
                  'created_at_server': '2026-12-17T13:00:00.000Z',
                },
              ],
            }),
            200,
          );
        }),
      );
      final report = await service.pushPendingEvents();
      expect(report.synced, 1);
      expect(report.pending, 2);
      expect(report.conflicts, 0);
      final category = (await syncPersistence.eventById(
        'local_category_created',
      ))!;
      expect(category.deliveryStatus, 'pending');
      expect(category.rejectionReason, contains('Error interno'));
      expect(category.serverSequence, isNull);
      expect(
        (await syncPersistence.eventById(
          'local_product_created',
        ))!.deliveryStatus,
        'pending',
      );
      expect(
        (await syncPersistence.eventById('local_event_1'))!.deliveryStatus,
        'delivered',
      );
      expect(await categoriaProjectionStore.findById('category_1'), isNotNull);
      expect(
        await productoProjectionStore.findProductById('product_1'),
        isNotNull,
      );
    },
  );

  test(
    'duplicate con original_sync_status conflict no marca delivered',
    () async {
      await localEventStore.appendAndApply(
        _localEspacioEvent(),
        refs: const [
          LocalEventRef.affects(refType: 'espacio', refId: 'local_space_1'),
          LocalEventRef.requiresUnique(
            refType: 'espacio_identificacion',
            refId: 'terraza',
          ),
        ],
      );

      final service = SyncPushService(
        syncPersistence: syncPersistence,
        endpointConfig: SyncEndpointConfig(
          initialBaseUrl: 'http://localhost:3000',
        ),
        conflictProjectionCleaner: SyncConflictProjectionCleaner(
          espacioProjectionStore: espacioProjectionStore,
          categoriaProjectionStore: DriftCategoriaProjectionStore(
            categoriaDao: CategoriaDao(db),
          ),
          categoriaConflictProjectionRestorer:
              CategoriaConflictProjectionRestorer(
                DriftCategoriaProjectionStore(categoriaDao: CategoriaDao(db)),
              ),
          categoriaMovidaConflictProjectionRestorer:
              CategoriaMovidaConflictProjectionRestorer(
                DriftCategoriaProjectionStore(categoriaDao: CategoriaDao(db)),
              ),
        ),
        client: MockClient((request) async {
          expect(request.method, 'POST');
          expect(request.url.path, '/sync/push');

          return http.Response(
            jsonEncode({
              'results': [
                {
                  'event_id': 'local_event_1',
                  'status': 'duplicate',
                  'original_sync_status': 'conflict',
                  'server_sequence': 13,
                  'created_at_server': '2026-06-09T20:31:00.000Z',
                  'reason': 'Ya existe un espacio con identificacion terraza.',
                },
              ],
              'server_time': '2026-06-09T20:31:00.000Z',
            }),
            200,
            headers: const {'content-type': 'application/json'},
          );
        }),
      );

      final report = await service.pushPendingEvents();
      final event = (await db.select(db.events).get()).single;
      final refs = await db.select(db.eventRefs).get();
      final espacios = await espacioDao.obtenerEspacios();

      expect(report.synced, 0);
      expect(report.conflicts, 1);
      expect(event.deliveryStatus, 'conflict');
      expect(event.serverSequence, 13);
      expect(event.rejectionReason, contains('identificacion terraza'));
      expect(refs.map((ref) => ref.source).toSet(), {'server'});
      expect(refs.map((ref) => ref.serverSequence).toSet(), {13});
      expect(espacios, isEmpty);
    },
  );

  test(
    'envía un evento dependiente después de entregar su base local',
    () async {
      final created = _localCategoriaCreada();
      final updated = _localCategoriaActualizada();
      await localEventStore.appendAndApply(
        created,
        refs: const [
          LocalEventRef.affects(refType: 'category', refId: 'category_1'),
        ],
      );
      await localEventStore.appendAndApply(
        updated,
        refs: const [
          LocalEventRef.affects(refType: 'category', refId: 'category_1'),
        ],
      );

      var requestCount = 0;
      final service = SyncPushService(
        syncPersistence: syncPersistence,
        endpointConfig: SyncEndpointConfig(
          initialBaseUrl: 'http://localhost:3000',
        ),
        conflictProjectionCleaner: SyncConflictProjectionCleaner(
          espacioProjectionStore: espacioProjectionStore,
          categoriaProjectionStore: categoriaProjectionStore,
          categoriaConflictProjectionRestorer:
              CategoriaConflictProjectionRestorer(categoriaProjectionStore),
          categoriaMovidaConflictProjectionRestorer:
              CategoriaMovidaConflictProjectionRestorer(
                categoriaProjectionStore,
              ),
        ),
        client: MockClient((request) async {
          requestCount++;
          final body = jsonDecode(request.body) as Map<String, Object?>;
          final sentEvents = (body['events'] as List).cast<Map>();
          final expectedEvent = requestCount == 1 ? created : updated;
          expect(sentEvents, hasLength(1));
          expect(sentEvents.single['event_id'], expectedEvent.eventId);

          return http.Response(
            jsonEncode({
              'results': [
                {
                  'event_id': expectedEvent.eventId,
                  'status': 'accepted',
                  'server_sequence': requestCount,
                  'created_at_server': '2026-06-09T20:31:00.000Z',
                },
              ],
            }),
            200,
            headers: const {'content-type': 'application/json'},
          );
        }),
      );

      final firstReport = await service.pushPendingEvents();
      var events = await db.select(db.events).get();
      expect(firstReport.total, 2);
      expect(firstReport.synced, 1);
      expect(firstReport.pending, 1);
      expect(
        events
            .singleWhere((event) => event.eventId == created.eventId)
            .deliveryStatus,
        'delivered',
      );
      expect(
        events
            .singleWhere((event) => event.eventId == updated.eventId)
            .deliveryStatus,
        'pending',
      );

      final secondReport = await service.pushPendingEvents();
      events = await db.select(db.events).get();
      expect(secondReport.total, 1);
      expect(secondReport.synced, 1);
      expect(secondReport.pending, 0);
      expect(requestCount, 2);
      expect(
        events
            .singleWhere((event) => event.eventId == updated.eventId)
            .deliveryStatus,
        'delivered',
      );
    },
  );

  test(
    'envía creación, edición y movimiento de inventario en orden causal',
    () async {
      final commandService = InventoryCommandService(
        eventStore: localEventStore,
        commandContext: const LocalCommandContext(
          deviceId: 'device_tablet_01',
          userId: 'user_01',
        ),
        inventoryProjectionStore: inventoryProjectionStore,
      );
      await commandService.crearRecurso(
        const CrearRecursoInventarioCommand(
          nombre: 'Harina',
          defaultUnitId: InventoryUnitIds.kilogram,
        ),
      );
      final item = (await db.select(db.inventoryItems).get()).single;
      await commandService.editarRecurso(
        EditarRecursoInventarioCommand(
          inventoryItemId: item.id,
          nombre: 'Harina integral',
          movementType: TipoMovimientoInventario.stockReceipt,
          quantityDeltaAtomic: 100,
        ),
      );
      final expectedEvents = await db.select(db.events).get();
      expectedEvents.sort(
        (left, right) => left.localSequence.compareTo(right.localSequence),
      );

      var requestCount = 0;
      final service = SyncPushService(
        syncPersistence: syncPersistence,
        endpointConfig: SyncEndpointConfig(
          initialBaseUrl: 'http://localhost:3000',
        ),
        conflictProjectionCleaner: SyncConflictProjectionCleaner(
          espacioProjectionStore: espacioProjectionStore,
          categoriaProjectionStore: categoriaProjectionStore,
          inventoryProjectionStore: inventoryProjectionStore,
          categoriaConflictProjectionRestorer:
              CategoriaConflictProjectionRestorer(categoriaProjectionStore),
          categoriaMovidaConflictProjectionRestorer:
              CategoriaMovidaConflictProjectionRestorer(
                categoriaProjectionStore,
              ),
        ),
        client: MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, Object?>;
          final sentEvents = (body['events'] as List).cast<Map>();
          expect(sentEvents, hasLength(1));
          expect(
            sentEvents.single['event_id'],
            expectedEvents[requestCount].eventId,
          );
          requestCount++;
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'event_id': sentEvents.single['event_id'],
                  'status': 'accepted',
                  'server_sequence': requestCount,
                  'created_at_server': '2026-08-29T20:31:00.000Z',
                },
              ],
            }),
            200,
            headers: const {'content-type': 'application/json'},
          );
        }),
      );

      final first = await service.pushPendingEvents();
      final second = await service.pushPendingEvents();
      final third = await service.pushPendingEvents();

      expect((first.synced, first.pending), (1, 2));
      expect((second.synced, second.pending), (1, 1));
      expect((third.synced, third.pending), (1, 0));
      expect(requestCount, 3);
    },
  );

  test(
    'espera a entregar una categoría local antes de enviar el artículo',
    () async {
      final category = _localCategoriaCreada();
      final product = _localProductoCreado();
      await localEventStore.appendAndApply(
        category,
        refs: const [
          LocalEventRef.affects(refType: 'category', refId: 'category_1'),
        ],
      );
      await localEventStore.appendAndApply(
        product,
        refs: const [
          LocalEventRef.affects(refType: 'product', refId: 'product_1'),
          LocalEventRef.affects(
            refType: 'product_variant',
            refId: '00000000-0000-4000-8000-000000000001',
          ),
          LocalEventRef(
            refType: 'category',
            refId: 'category_1',
            relationship: 'uses',
          ),
        ],
      );

      var requestCount = 0;
      final service = SyncPushService(
        syncPersistence: syncPersistence,
        endpointConfig: SyncEndpointConfig(
          initialBaseUrl: 'http://localhost:3000',
        ),
        conflictProjectionCleaner: SyncConflictProjectionCleaner(
          espacioProjectionStore: espacioProjectionStore,
          categoriaProjectionStore: categoriaProjectionStore,
          productoProjectionStore: productoProjectionStore,
          categoriaConflictProjectionRestorer:
              CategoriaConflictProjectionRestorer(categoriaProjectionStore),
          categoriaMovidaConflictProjectionRestorer:
              CategoriaMovidaConflictProjectionRestorer(
                categoriaProjectionStore,
              ),
        ),
        client: MockClient((request) async {
          requestCount++;
          final body = jsonDecode(request.body) as Map<String, Object?>;
          final sentEvents = (body['events'] as List).cast<Map>();
          final expected = requestCount == 1 ? category : product;
          expect(sentEvents, hasLength(1));
          expect(sentEvents.single['event_id'], expected.eventId);
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'event_id': expected.eventId,
                  'status': 'accepted',
                  'server_sequence': requestCount,
                  'created_at_server': '2026-08-05T20:31:00.000Z',
                },
              ],
            }),
            200,
            headers: const {'content-type': 'application/json'},
          );
        }),
      );

      final first = await service.pushPendingEvents();
      final second = await service.pushPendingEvents();

      expect(first.synced, 1);
      expect(first.pending, 1);
      expect(second.synced, 1);
      expect(second.pending, 0);
      expect(requestCount, 2);
    },
  );

  test(
    'propaga el conflicto de la base y restaura movimientos dependientes',
    () async {
      final created1 = _localCategoriaCreada();
      final created2 = _localCategoria2Creada();
      for (final entry in [(created1, 5), (created2, 6)]) {
        await localEventStore.appendAndApply(
          entry.$1,
          refs: [
            LocalEventRef.affects(
              refType: 'category',
              refId: entry.$1.aggregateId,
            ),
          ],
        );
        await syncPersistence.updateEventSyncStatus(
          entry.$1.eventId,
          'delivered',
          serverSequence: entry.$2,
        );
        await categoriaProjectionStore.advanceLastServerSequence(
          entry.$1.aggregateId,
          entry.$2,
        );
      }

      final movementA = _localCategoriaMovidaA();
      final movementB = _localCategoriaMovidaB();
      for (final event in [movementA, movementB]) {
        await localEventStore.appendAndApply(
          event,
          refs: const [
            LocalEventRef.affects(refType: 'category', refId: 'category_1'),
            LocalEventRef.affects(refType: 'category', refId: 'category_2'),
          ],
        );
      }

      final service = SyncPushService(
        syncPersistence: syncPersistence,
        endpointConfig: SyncEndpointConfig(
          initialBaseUrl: 'http://localhost:3000',
        ),
        conflictProjectionCleaner: SyncConflictProjectionCleaner(
          espacioProjectionStore: espacioProjectionStore,
          categoriaProjectionStore: categoriaProjectionStore,
          categoriaConflictProjectionRestorer:
              CategoriaConflictProjectionRestorer(categoriaProjectionStore),
          categoriaMovidaConflictProjectionRestorer:
              CategoriaMovidaConflictProjectionRestorer(
                categoriaProjectionStore,
              ),
        ),
        client: MockClient((request) async {
          final body = jsonDecode(request.body) as Map<String, Object?>;
          final sentEvents = (body['events'] as List).cast<Map>();
          expect(sentEvents, hasLength(1));
          expect(sentEvents.single['event_id'], movementA.eventId);

          return http.Response(
            jsonEncode({
              'results': [
                {
                  'event_id': movementA.eventId,
                  'status': 'conflict',
                  'server_sequence': 7,
                  'reason': 'El orden oficial ya cambió.',
                },
              ],
            }),
            200,
            headers: const {'content-type': 'application/json'},
          );
        }),
      );

      final report = await service.pushPendingEvents();
      final events = await db.select(db.events).get();
      final categories = await categoriaDao.obtenerCategorias();

      expect(report.total, 2);
      expect(report.conflicts, 2);
      expect(report.pending, 0);
      expect(
        events
            .where(
              (event) =>
                  event.eventId == movementA.eventId ||
                  event.eventId == movementB.eventId,
            )
            .map((event) => event.deliveryStatus)
            .toSet(),
        {'conflict'},
      );
      expect(categories.map((category) => category.id), [
        'category_1',
        'category_2',
      ]);
      expect(categories.map((category) => category.sortOrder), [0, 1]);
      expect(categories.map((category) => category.version), [1, 1]);
      expect(categories.map((category) => category.lastEventId), [
        created1.eventId,
        created2.eventId,
      ]);
      expect(categories.map((category) => category.lastServerSequence), [5, 6]);
    },
  );

  test('conflicto de push restaura categoria_eliminada', () async {
    final created = _localCategoriaCreada();
    await localEventStore.appendAndApply(
      created,
      refs: const [
        LocalEventRef.affects(refType: 'category', refId: 'category_1'),
      ],
    );
    await syncPersistence.updateEventSyncStatus(
      created.eventId,
      'delivered',
      serverSequence: 5,
    );
    await categoriaProjectionStore.advanceLastServerSequence('category_1', 5);
    final deletion = _localCategoriaEliminada();
    await localEventStore.appendAndApply(
      deletion,
      refs: const [
        LocalEventRef.affects(refType: 'category', refId: 'category_1'),
      ],
    );

    final deletionRestorer = CategoriaEliminadaConflictProjectionRestorer(
      categoriaProjectionStore,
    );
    final service = SyncPushService(
      syncPersistence: syncPersistence,
      endpointConfig: SyncEndpointConfig(
        initialBaseUrl: 'http://localhost:3000',
      ),
      conflictProjectionCleaner: SyncConflictProjectionCleaner(
        espacioProjectionStore: espacioProjectionStore,
        categoriaProjectionStore: categoriaProjectionStore,
        productoProjectionStore: productoProjectionStore,
        categoriaConflictProjectionRestorer:
            CategoriaConflictProjectionRestorer(categoriaProjectionStore),
        categoriaMovidaConflictProjectionRestorer:
            CategoriaMovidaConflictProjectionRestorer(categoriaProjectionStore),
        categoriaEliminadaConflictProjectionRestorer: deletionRestorer,
      ),
      client: MockClient((request) async {
        final body = jsonDecode(request.body) as Map<String, Object?>;
        final sentEvents = (body['events'] as List).cast<Map>();
        expect(sentEvents.single['event_type'], 'categoria_eliminada');
        return http.Response(
          jsonEncode({
            'results': [
              {
                'event_id': deletion.eventId,
                'status': 'conflict',
                'server_sequence': 6,
                'reason': 'La categoría recibió un artículo oficial.',
              },
            ],
          }),
          200,
          headers: const {'content-type': 'application/json'},
        );
      }),
    );

    final report = await service.pushPendingEvents();

    expect(report.conflicts, 1);
    final category = await categoriaDao.obtenerCategoriaPorId('category_1');
    expect(category?.name, 'Bebidas');
    expect(category?.lastServerSequence, 5);
    final storedDeletion = await (db.select(
      db.events,
    )..where((event) => event.eventId.equals(deletion.eventId))).getSingle();
    expect(storedDeletion.deliveryStatus, 'conflict');
  });
}

SyncEvent _localEspacioEvent() {
  return SyncEvent(
    eventId: 'local_event_1',
    aggregateType: 'espacio',
    aggregateId: 'local_space_1',
    eventType: 'espacio_creado',
    deviceId: 'device_tablet_01',
    userId: 'user_01',
    createdAtLocal: DateTime.parse('2026-06-09T20:30:00.000Z'),
    baseVersion: 1,
    payload: const {
      'nombre': 'Terraza',
      'identificacion': 'terraza',
      'visibilidad': 'sin_restriccion',
    },
  );
}

SyncEvent _localCategoriaCreada() {
  return SyncEvent(
    eventId: 'local_category_created',
    aggregateType: 'category',
    aggregateId: 'category_1',
    eventType: 'categoria_creada',
    deviceId: 'device_tablet_01',
    userId: 'user_01',
    createdAtLocal: DateTime.parse('2026-06-09T20:30:00.000Z'),
    baseVersion: 1,
    payload: const {'name': 'Bebidas', 'color_key': 'cyan', 'sort_order': 0},
  );
}

SyncEvent _localCategoriaActualizada() {
  return SyncEvent(
    eventId: 'local_category_updated',
    aggregateType: 'category',
    aggregateId: 'category_1',
    eventType: 'categoria_actualizada',
    deviceId: 'device_tablet_01',
    userId: 'user_01',
    createdAtLocal: DateTime.parse('2026-06-09T20:30:01.000Z'),
    baseVersion: 1,
    payload: const {
      'base_event_id': 'local_category_created',
      'changed_fields': ['name'],
      'changes': {
        'name': {'from': 'Bebidas', 'to': 'Bebidas frías'},
      },
    },
  );
}

SyncEvent _localCategoriaEliminada() {
  return SyncEvent(
    eventId: 'local_category_deleted',
    aggregateType: 'category',
    aggregateId: 'category_1',
    eventType: 'categoria_eliminada',
    deviceId: 'device_tablet_01',
    userId: 'user_01',
    createdAtLocal: DateTime.parse('2026-06-09T20:30:02.000Z'),
    baseServerSequence: 5,
    baseVersion: 1,
    payload: const {
      'base_event_id': 'local_category_created',
      'deleted_category': {
        'name': 'Bebidas',
        'color_key': 'cyan',
        'sort_order': 0,
        'active': true,
        'created_event_id': 'local_category_created',
      },
      'product_resolution': {'type': 'none'},
      'linked_products': [],
      'shifted_categories': [],
    },
  );
}

SyncEvent _localProductoCreado() {
  return SyncEvent(
    eventId: 'local_product_created',
    aggregateType: ProductoCreadoPayload.aggregateType,
    aggregateId: 'product_1',
    eventType: ProductoCreadoPayload.eventType,
    deviceId: 'device_tablet_01',
    userId: 'user_01',
    createdAtLocal: DateTime.parse('2026-08-05T20:30:01.000Z'),
    baseVersion: 1,
    payload: ProductoCreadoPayload.simple(
      nombre: 'Café',
      categoriaId: 'category_1',
      varianteId: '00000000-0000-4000-8000-000000000001',
      precioVentaMenor: 4550,
      dependenciaCategoria: const ProductoCreadoDependencia(
        refId: 'category_1',
        dependsOnEventId: 'local_category_created',
      ),
    ).toJson(),
  );
}

SyncEvent _localCategoria2Creada() {
  return SyncEvent(
    eventId: 'local_category_2_created',
    aggregateType: 'category',
    aggregateId: 'category_2',
    eventType: 'categoria_creada',
    deviceId: 'device_tablet_01',
    userId: 'user_01',
    createdAtLocal: DateTime.parse('2026-06-09T20:30:00.500Z'),
    baseVersion: 1,
    payload: const {
      'name': 'Alimentos',
      'color_key': 'orange',
      'sort_order': 1,
    },
  );
}

SyncEvent _localCategoriaMovidaA() {
  return SyncEvent(
    eventId: 'local_movement_a',
    aggregateType: 'category',
    aggregateId: 'category_1',
    eventType: 'categoria_movida',
    deviceId: 'device_tablet_01',
    userId: 'user_01',
    createdAtLocal: DateTime.utc(2026, 6, 9, 20, 32),
    baseServerSequence: 5,
    baseVersion: 1,
    payload: const {
      'base_event_id': 'local_category_created',
      'changed_fields': ['sort_order'],
      'changes': {
        'sort_order': {'from': 0, 'to': 1},
      },
      'displaced_category': {
        'category_id': 'category_2',
        'base_event_id': 'local_category_2_created',
        'base_version': 1,
        'base_server_sequence': 6,
        'sort_order': {'from': 1, 'to': 0},
      },
    },
  );
}

SyncEvent _localCategoriaMovidaB() {
  return SyncEvent(
    eventId: 'local_movement_b',
    aggregateType: 'category',
    aggregateId: 'category_1',
    eventType: 'categoria_movida',
    deviceId: 'device_tablet_01',
    userId: 'user_01',
    createdAtLocal: DateTime.utc(2026, 6, 9, 20, 32, 1),
    baseServerSequence: 5,
    baseVersion: 2,
    payload: const {
      'base_event_id': 'local_movement_a',
      'changed_fields': ['sort_order'],
      'changes': {
        'sort_order': {'from': 1, 'to': 0},
      },
      'displaced_category': {
        'category_id': 'category_2',
        'base_event_id': 'local_movement_a',
        'base_version': 2,
        'base_server_sequence': 6,
        'sort_order': {'from': 0, 'to': 1},
      },
    },
  );
}

class _RecordingCategoryRestoration extends DriftCategoriaProjectionStore {
  _RecordingCategoryRestoration(
    CategoriaDao dao,
    this.restored, {
    required this.fail,
  }) : super(categoriaDao: dao);

  final List<String> restored;
  final bool fail;

  @override
  Future<void> deleteCreatedByEvent(String eventId) async {
    restored.add(eventId);
    if (fail) throw StateError('Fallo al restaurar categoría');
    await super.deleteCreatedByEvent(eventId);
  }
}

class _RecordingProductRestoration extends DriftProductoProjectionStore {
  _RecordingProductRestoration(ProductoDao dao, this.restored)
    : super(productoDao: dao);

  final List<String> restored;

  @override
  Future<void> deleteCreatedByEvent(String eventId) async {
    restored.add(eventId);
    await super.deleteCreatedByEvent(eventId);
  }
}
