import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/commands/articulos/crear_articulo_command.dart';
import 'package:pos_flutter/application/commands/articulos/crear_articulo_variante_command.dart';
import 'package:pos_flutter/application/sync/models/sync_event.dart';
import 'package:pos_flutter/application/sync/payloads/producto_actualizado_payload.dart';
import 'package:pos_flutter/application/sync/payloads/producto_creado_payload.dart';
import '../../../support/product_supplier_harness.dart';

void main() {
  test(
    'eco confirma la variante retirada por ese evento y conserva retiros anteriores',
    () async {
      final h = ProductSupplierHarness();
      addTearDown(h.dispose);
      await h.commands.crearArticulo(
        const CrearArticuloCommand.conVariantes(
          nombre: 'Producto',
          variantes: [
            CrearArticuloVarianteCommand(
              nombre: 'Normal',
              precioVenta: '40',
              costoEstandar: '30',
            ),
            CrearArticuloVarianteCommand(
              nombre: 'Mayoreo',
              precioVenta: '37',
              costoEstandar: '35',
            ),
          ],
        ),
      );
      final creation = h.appends.last.event;
      final before = await h.tracking.products.snapshot(creation.aggregateId);
      final removedId = before.variantes.last.id;
      final kept = ProductoCreadoPayload.fromJson({
        ...before.toJson(),
        'variants': [before.variantes.first.toJson()],
      });
      final removal = SyncEvent(
        eventId: '10000000-0000-4000-8000-000000000001',
        aggregateType: 'product',
        aggregateId: creation.aggregateId,
        eventType: ProductoActualizadoPayload.eventType,
        deviceId: 'test',
        userId: 'test',
        createdAtLocal: DateTime.utc(2026),
        baseVersion: 1,
        payload: ProductoActualizadoPayload(
          baseEventId: creation.eventId,
          before: before,
          after: kept,
        ).toJson(),
      );
      await h.tracking.products.applyUpdate(removal, kept);
      await h.tracking.processor.apply(
        removal.copyWith(serverSequence: 20854, deliveryStatus: 'delivered'),
      );
      var removed = (await h.db.productoDao.obtenerVariantePorId(removedId))!;
      expect(removed.active, false);
      expect(removed.lastEventId, removal.eventId);
      expect(removed.lastServerSequence, 20854);

      final later = removal.copyWith(
        eventId: '10000000-0000-4000-8000-000000000002',
        baseVersion: 2,
        payload: ProductoActualizadoPayload(
          baseEventId: removal.eventId,
          before: kept,
          after: kept,
        ).toJson(),
      );
      await h.tracking.products.applyUpdate(later, kept);
      final echo = later.copyWith(
        serverSequence: 40109,
        deliveryStatus: 'delivered',
      );
      await h.tracking.processor.apply(echo);
      await h.tracking.processor.apply(echo);
      removed = (await h.db.productoDao.obtenerVariantePorId(removedId))!;
      final active = (await h.db.productoDao.obtenerVariantePorId(
        kept.variantes.single.id,
      ))!;
      expect(removed.lastEventId, removal.eventId);
      expect(removed.lastServerSequence, 20854);
      expect(active.lastEventId, later.eventId);
      expect(active.lastServerSequence, 40109);
      expect(
        (await h.db.productoDao.obtenerProductoPorId(
          creation.aggregateId,
        ))!.lastServerSequence,
        40109,
      );
    },
  );
}
