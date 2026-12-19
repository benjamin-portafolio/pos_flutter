import '../../../support/historical_line_pricing_schema.dart';
import 'package:pos_flutter/data/local/drift/customer_card_schema.dart';
import 'dart:convert';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pos_flutter/application/sync/exceptions/sync_push_exception.dart';
import 'package:pos_flutter/application/sync/revalidation/supplier_order_layout_pending_validator.dart';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';
import 'package:pos_flutter/application/commands/articulos/crear_articulo_command.dart';
import 'package:pos_flutter/application/commands/articulos/crear_articulo_variante_command.dart';
import 'package:pos_flutter/application/commands/proveedores/save_supplier_order_layout_command.dart';
import 'package:pos_flutter/application/commands/proveedores/supplier_order_layout_command_service.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/sync/handlers/supplier_order_layout_event_handler.dart';
import 'package:pos_flutter/application/sync/models/sync_event.dart';
import 'package:pos_flutter/application/sync/payloads/supplier_order_layout_saved_payload.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/drift/current_database_schema.dart';
import 'package:pos_flutter/data/local/drift/offer_pricing_schema.dart';
import 'package:pos_flutter/data/local/drift/supplier_order_layout_schema.dart';
import 'package:pos_flutter/domain/articulos/proveedor_variante.dart';
import 'package:pos_flutter/domain/inventario/inventory_unit_ids.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;
import '../../../support/product_supplier_harness.dart';
import '../../../support/supplier_order_harness.dart';

Future<String> seedLayout(ProductSupplierHarness h) async {
  final supplier = await h.supplier('Principal');
  await h.commands.crearArticulo(
    CrearArticuloCommand.conVariantes(
      nombre: 'Bebida',
      variantes: [
        for (final name in ['Agua', 'Jugo', 'Refresco'])
          CrearArticuloVarianteCommand.conProveedores(
            nombre: name,
            precioVenta: '10',
            costoEstandar: null,
            inventoryUnitId: InventoryUnitIds.piece,
            initialStockQuantity: '0',
            proveedores: [
              ProveedorVariante(
                proveedorId: supplier,
                precioInformadoMenor: 100,
                fechaInformadaMs: 100,
              ),
            ],
          ),
      ],
    ),
  );
  return supplier;
}

SupplierOrderLayoutCommandService layoutCommands(ProductSupplierHarness h) =>
    SupplierOrderLayoutCommandService(
      store: h.tracking.layouts,
      events: h.tracking.events,
      context: h.tracking.context,
      config: h.tracking.config,
      history: h.tracking.history,
    );
Future<List<String>> candidateIds(
  ProductSupplierHarness h,
  String supplier,
) async => (await h.tracking.orders.candidates())
    .where((c) => c.supplierId == supplier)
    .map((c) => c.variantId)
    .toList();
SyncEvent official(SyncEvent event, int sequence) => event.copyWith(
  serverSequence: sequence,
  createdAtServer: DateTime.utc(2026, 12, 5),
  deliveryStatus: 'delivered',
);
Future<void> accredit(ProductSupplierHarness h) async {
  var sequence = 0;
  for (final e in await h.tracking.storedEvents()) {
    await h.tracking.remote.applySyncedEvents([official(e, ++sequence)]);
  }
}

void main() {
  for (final mode in AppMode.values) {
    test(
      '${mode.name}: guarda, ordena y conserva catálogo, cotizaciones y pedidos',
      () async {
        final h = ProductSupplierHarness(mode: mode);
        addTearDown(h.dispose);
        final supplier = await seedLayout(h),
            ids = await candidateIds(h, await h.supplier('Vacío'));
        expect(ids, isEmpty);
        final original = await candidateIds(h, supplier);
        final products = await h.db.select(h.db.productVariants).get(),
            prices = await h.db.select(h.db.variantSuppliers).get();
        final doc = await h.newOrder(supplierId: supplier, quantity: 1);
        await h.orders.save(await h.orderCommand(doc));
        final saved = (await h.tracking.orders.find(
          doc.orderId,
        ))!.document.toJson();
        await layoutCommands(h).save(
          SaveSupplierOrderLayoutCommand(
            supplierId: supplier,
            base: null,
            variantIds: original.reversed.toList(),
          ),
        );
        expect(await candidateIds(h, supplier), original.reversed.toList());
        expect(await h.db.select(h.db.productVariants).get(), products);
        expect(await h.db.select(h.db.variantSuppliers).get(), prices);
        expect(
          (await h.tracking.orders.find(doc.orderId))!.document.toJson(),
          saved,
        );
        final event = (await h.tracking.storedEvents()).last;
        expect(
          event.deliveryStatus,
          mode == AppMode.standalone ? 'not_required' : 'pending',
        );
        final refs = await (h.db.select(
          h.db.eventRefs,
        )..where((r) => r.eventId.equals(event.eventId))).get();
        expect(refs.length, mode == AppMode.standalone ? 0 : 5);
        await SupplierOrderLayoutEventHandler(h.tracking.layouts).apply(event);
        expect((await h.tracking.layouts.find(supplier))!.version, 1);
        await expectLater(
          layoutCommands(h).save(
            SaveSupplierOrderLayoutCommand(
              supplierId: supplier,
              base: null,
              variantIds: original,
            ),
          ),
          throwsStateError,
        );
        expect(await candidateIds(h, supplier), original.reversed.toList());
      },
    );
  }
  test(
    'dos dispositivos: eco con cadena pendiente, conflicto y llegada oficial',
    () async {
      final a = ProductSupplierHarness(mode: AppMode.serverSync),
          b = ProductSupplierHarness(mode: AppMode.serverSync);
      addTearDown(a.dispose);
      addTearDown(b.dispose);
      final supplier = await seedLayout(a);
      await accredit(a);
      final catalog = await a.tracking.storedEvents();
      await b.tracking.remote.applySyncedEvents(catalog);
      final ids = await candidateIds(a, supplier);
      await layoutCommands(a).save(
        SaveSupplierOrderLayoutCommand(
          supplierId: supplier,
          base: null,
          variantIds: ids.reversed.toList(),
        ),
      );
      final first = official(
        (await a.tracking.storedEvents()).last,
        catalog.length + 1,
      );
      await a.tracking.remote.applySyncedEvents([first]);
      await b.tracking.remote.applySyncedEvents([first]);
      expect(await candidateIds(a, supplier), await candidateIds(b, supplier));
      final baseA = (await a.tracking.layouts.find(supplier))!,
          baseB = (await b.tracking.layouts.find(supplier))!;
      await layoutCommands(a).save(
        SaveSupplierOrderLayoutCommand(
          supplierId: supplier,
          base: baseA,
          variantIds: ids,
        ),
      );
      final pending = (await a.tracking.storedEvents()).last;
      final nextBase = (await a.tracking.layouts.find(supplier))!;
      await layoutCommands(a).save(
        SaveSupplierOrderLayoutCommand(
          supplierId: supplier,
          base: nextBase,
          variantIds: [ids[1], ids[0], ids[2]],
        ),
      );
      // Echo the first of two local moves, advancing the cursor of the optimistic head.
      final move = official(pending, catalog.length + 2);
      await a.tracking.remote.applySyncedEvents([move]);
      await b.tracking.remote.applySyncedEvents([move]);
      expect((await a.tracking.layouts.find(supplier))!.version, 3);
      final currentB = (await b.tracking.layouts.find(supplier))!;
      await layoutCommands(b).save(
        SaveSupplierOrderLayoutCommand(
          supplierId: supplier,
          base: currentB,
          variantIds: [ids[2], ids[0], ids[1]],
        ),
      );
      final winner = official(
        (await b.tracking.storedEvents()).last,
        catalog.length + 3,
      );
      await b.tracking.remote.applySyncedEvents([winner]);
      await a.tracking.remote.applySyncedEvents([winner]);
      expect(await candidateIds(a, supplier), await candidateIds(b, supplier));
      expect((await a.tracking.layouts.find(supplier))!.version, 3);
      expect(
        (await a.tracking.storedEvents()).where(
          (e) => e.deliveryStatus == 'conflict',
        ),
        hasLength(1),
      );
      expect(baseB.variantIds, ids.reversed.toList());
    },
  );
  test(
    'variantes dormidas mantienen posición y las nuevas van al final',
    () async {
      final h = ProductSupplierHarness();
      addTearDown(h.dispose);
      final supplier = await seedLayout(h),
          ids = await candidateIds(h, await h.supplier('Otro'));
      expect(ids, isEmpty);
      final original = await candidateIds(h, supplier);
      await layoutCommands(h).save(
        SaveSupplierOrderLayoutCommand(
          supplierId: supplier,
          base: null,
          variantIds: original.reversed.toList(),
        ),
      );
      await (h.db.update(h.db.productVariants)
            ..where((v) => v.id.equals(original[1])))
          .write(const ProductVariantsCompanion(active: Value(false)));
      expect(await candidateIds(h, supplier), [original[2], original[0]]);
      expect(
        (await h.tracking.layouts.find(supplier))!.variantIds,
        original.reversed.toList(),
      );
      await h.commands.crearArticulo(
        CrearArticuloCommand.conVariantes(
          nombre: 'Agua nueva',
          variantes: [
            CrearArticuloVarianteCommand.conProveedores(
              nombre: null,
              precioVenta: '10',
              costoEstandar: null,
              inventoryUnitId: InventoryUnitIds.piece,
              initialStockQuantity: '0',
              proveedores: [
                ProveedorVariante(
                  proveedorId: supplier,
                  precioInformadoMenor: 100,
                  fechaInformadaMs: 100,
                ),
              ],
            ),
          ],
        ),
      );
      final after = await candidateIds(h, supplier);
      expect(after.take(2), [original[2], original[0]]);
      expect(after.length, 3);
    },
  );
  test(
    'servidor antiguo conserva el evento pendiente y evita enviarlo',
    () async {
      final h = ProductSupplierHarness(mode: AppMode.serverSync);
      addTearDown(h.dispose);
      final supplier = await seedLayout(h);
      await accredit(h);
      final ids = await candidateIds(h, supplier);
      await layoutCommands(h).save(
        SaveSupplierOrderLayoutCommand(
          supplierId: supplier,
          base: null,
          variantIds: ids.reversed.toList(),
        ),
      );
      var posts = 0;
      final client = MockClient((request) async {
        if (request.method == 'POST') posts++;
        return http.Response(
          jsonEncode({
            'status': 'ok',
            'latest_server_sequence': 100,
            'server_time': '2026-12-05T12:00:00Z',
            'capabilities': <String>[],
          }),
          200,
        );
      });
      addTearDown(client.close);
      await expectLater(
        h.tracking
            .push('http://layout.test', client: client)
            .pushPendingEvents(),
        throwsA(isA<SyncPushException>()),
      );
      expect(posts, 0);
      expect((await h.tracking.storedEvents()).last.deliveryStatus, 'pending');
      expect(await candidateIds(h, supplier), ids.reversed.toList());
    },
  );
  test(
    'dependencia rechazada retira primero el layout y permite revertir el catálogo',
    () async {
      final h = ProductSupplierHarness(mode: AppMode.serverSync);
      addTearDown(h.dispose);
      final supplier = await seedLayout(h),
          ids = await candidateIds(h, await h.supplier('Sin variantes'));
      expect(ids, isEmpty);
      final original = await candidateIds(h, supplier);
      await layoutCommands(h).save(
        SaveSupplierOrderLayoutCommand(
          supplierId: supplier,
          base: null,
          variantIds: original.reversed.toList(),
        ),
      );
      final events = await h.tracking.storedEvents();
      final product = events.singleWhere((e) => e.aggregateType == 'product');
      await h.tracking.history.updateEventSyncStatus(
        product.eventId,
        'rejected',
      );
      final layout = events.singleWhere(
        (e) => e.eventType == SupplierOrderLayoutSavedPayload.eventType,
      );
      final validator = SupplierOrderLayoutPendingValidator(
        h.tracking.layouts,
        h.tracking.history,
      );
      final conflict = await validator.validate(layout, {});
      expect(conflict, isNotNull);
      await validator.restore(layout, conflict!);
      await h.tracking.cleaner.hideConflictProjection(product);
      expect(await h.tracking.layouts.find(supplier), isNull);
      expect(await h.db.select(h.db.productVariants).get(), isEmpty);
      expect(
        await h.db.customSelect('PRAGMA foreign_key_check').get(),
        isEmpty,
      );
    },
  );
  test(
    'contrato rechaza duplicados, ids inválidos y base ausente con estado anterior',
    () {
      final id = const Uuid().v4();
      final json = {
        'supplier_id': id,
        'base_event_id': null,
        'before': <String>[],
        'after': [id],
        'dependency_event_ids': <String>[],
      };
      expect(SupplierOrderLayoutSavedPayload.fromJson(json).toJson(), json);
      for (final patch in [
        {
          'after': [id, id],
        },
        {
          'after': ['invalid'],
        },
        {
          'before': [id],
        },
      ]) {
        expect(
          () => SupplierOrderLayoutSavedPayload.fromJson({...json, ...patch}),
          throwsFormatException,
        );
      }
    },
  );
  test(
    'v15 a v16: conservación, rollback, reconocimiento completo y rechazo de desconocidos',
    () async {
      final dir = await Directory.systemTemp.createTemp('layout-migration-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/test.sqlite');
      final h = ProductSupplierHarness(
        database: AppDatabase.forTesting(NativeDatabase(file)),
      );
      await seedLayout(h);
      final count = (await h.tracking.storedEvents()).length;
      await h.dispose();
      var raw = sqlite.sqlite3.open(file.path);
      removeLinePricingForHistoricalFixture(raw);
      for (final t in [
        'loyalty_movements',
        'customer_card_assignments',
        ...customerCardTableNames.reversed,
      ]) {
        raw.execute('DROP TABLE $t');
      }
      for (final t in supplierOrderLayoutTableNames.reversed) {
        raw.execute('DROP TABLE $t');
      }
      raw.execute('PRAGMA user_version=15');
      expect(hasRecognizedCompactBarcodeSchema(raw), isTrue);
      raw.close();
      await expectLater(
        prepareAppDatabase(
          file,
          afterAlterForTesting: (_) => throw StateError('injected'),
        ),
        throwsStateError,
      );
      raw = sqlite.sqlite3.open(file.path);
      expect(raw.select('PRAGMA user_version').single.values.single, 15);
      raw.close();
      await prepareAppDatabase(file);
      raw = sqlite.sqlite3.open(file.path);
      expect(hasCurrentAppDatabaseSchema(raw), isTrue);
      expect(raw.select('SELECT count(*) n FROM events').single['n'], count);
      raw.execute(
        'ALTER TABLE supplier_order_layout_items ADD COLUMN surprise TEXT',
      );
      raw.close();
      await expectLater(prepareAppDatabase(file), throwsStateError);
    },
  );
}
