import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';
import 'package:pos_flutter/application/commands/local_command_context.dart';
import 'package:pos_flutter/application/commands/proveedores/save_supplier_order_layout_command.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import '../support/product_supplier_harness.dart';
import '../application/commands/proveedores/supplier_order_layout_test.dart'
    show seedLayout, layoutCommands, candidateIds;

void main() {
  final url = Platform.environment['POS_SUPPLIER_LAYOUT_SYNC_URL'];
  test(
    'HTTP y PostgreSQL reales: dos SQLite, dependencias, eco, conflicto y reinicio',
    () async {
      final dir = await Directory.systemTemp.createTemp('layout-http-');
      final run = const Uuid().v4();
      ProductSupplierHarness terminal(String id) => ProductSupplierHarness(
        mode: AppMode.serverSync,
        database: AppDatabase.forTesting(
          NativeDatabase(File('${dir.path}/$id.sqlite')),
        ),
        context: LocalCommandContext(
          deviceId: 'layout-$run-$id',
          userId: 'synthetic-layouts',
        ),
      );
      var a = terminal('a');
      final b = terminal('b');
      Future<void> sync(ProductSupplierHarness h) async {
        for (var i = 0; i < 20; i++) {
          final pre = await h.tracking.preflight(url!).preflightPendingEvents();
          if (pre.requiresFullPullBeforePush) {
            await h.tracking.pull(url).pullAvailableEvents();
            await h.tracking.preflight(url).revalidatePendingEvents();
            continue;
          }
          final push = await h.tracking.push(url).pushPendingEvents();
          await h.tracking.pull(url).pullAvailableEvents();
          if (push.pending == 0 &&
              (await h.tracking.history.pendingEvents()).isEmpty) {
            return;
          }
        }
        fail('El orden no converge.');
      }

      try {
        final supplier = await seedLayout(a),
            ids = await candidateIds(a, await a.supplier('Sin variantes'));
        expect(ids, isEmpty);
        final original = await candidateIds(a, supplier);
        // The first layout depends on an offline supplier/product creation.
        await layoutCommands(a).save(
          SaveSupplierOrderLayoutCommand(
            supplierId: supplier,
            base: null,
            variantIds: original.reversed.toList(),
          ),
        );
        await sync(a);
        await b.tracking.pull(url!).pullAvailableEvents();
        expect(await candidateIds(a, supplier), original.reversed.toList());
        expect(await candidateIds(b, supplier), original.reversed.toList());
        final baseA = (await a.tracking.layouts.find(supplier))!,
            baseB = (await b.tracking.layouts.find(supplier))!;
        await layoutCommands(a).save(
          SaveSupplierOrderLayoutCommand(
            supplierId: supplier,
            base: baseA,
            variantIds: original,
          ),
        );
        await layoutCommands(b).save(
          SaveSupplierOrderLayoutCommand(
            supplierId: supplier,
            base: baseB,
            variantIds: [original[1], original[2], original[0]],
          ),
        );
        await sync(a);
        expect((await b.tracking.push(url).pushPendingEvents()).conflicts, 1);
        await b.tracking.pull(url).pullAvailableEvents();
        expect(await candidateIds(a, supplier), original);
        expect(await candidateIds(b, supplier), original);
        expect(
          (await b.tracking.storedEvents()).where(
            (e) => e.deliveryStatus == 'conflict',
          ),
          hasLength(1),
        );
        await a.dispose();
        a = terminal('a');
        expect(await candidateIds(a, supplier), original);
        await sync(a);
        expect(
          await candidateIds(a, supplier),
          await candidateIds(b, supplier),
        );
      } finally {
        await a.dispose();
        await b.dispose();
        await dir.delete(recursive: true);
      }
    },
    skip: url == null
        ? 'Requiere POS_SUPPLIER_LAYOUT_SYNC_URL con NestJS/PostgreSQL aislado.'
        : false,
  );
}
