import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';
import 'package:pos_flutter/application/commands/articulos/crear_articulo_recipe_component_command.dart';
import 'package:pos_flutter/application/commands/ventas/agregar_producto_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/actualizar_producto_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/cambiar_precio_linea_venta_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/confirmar_venta_command.dart';
import 'package:pos_flutter/application/commands/ventas/prepare_sale_adjustment.dart';
import 'package:pos_flutter/application/commands/ventas/registrar_devolucion_venta_command.dart';
import 'package:pos_flutter/application/sync/payloads/devolucion_venta_registrada_payload.dart';
import 'package:pos_flutter/application/sync/payloads/venta_confirmada_payload.dart';
import 'package:pos_flutter/application/sync/sync_health_service.dart';
import '../support/line_pricing_s5_terminal.dart';

void main() {
  final input = Platform.environment['POS_LINE_S5_HTTP'];
  test(
    'S5 HTTP manual recipe keeps consumption, cumulative refunds without ingredient restock',
    () async {
      final info = jsonDecode(File(input!).readAsStringSync()) as Map;
      final url = info['url'] as String;
      final directory = Directory('${File(input).parent.path}/recipe')
        ..createSync();
      final h = LinePricingS5Terminal(directory, 'recipe-device', url);
      try {
        await SyncHealthService(
          endpointConfig: h.endpoint,
          capabilityStore: h.capabilities,
        ).check();
        final resource = await h.create(initial: '10', name: 'S5 ingrediente');
        final product = await h.create(tracked: false, name: 'S5 receta');
        await h.save(
          product.productId,
          product.variantId,
          name: 'S5 receta',
          recipe: [
            CrearArticuloRecipeComponentCommand(
              inventoryItemId: resource.resourceId!,
              quantity: '2',
            ),
          ],
        );
        while ((await h.history.pendingEvents()).isNotEmpty) {
          final r = await h.push(url).pushPendingEvents();
          expect(r.rejected, 0);
          expect(r.conflicts, 0);
        }
        await h.drafts.agregar(
          AgregarProductoBorradorCommand(variantId: product.variantId),
        );
        final d = (await h.db.saleDao.findDraft(
          h.context.userId,
          h.context.deviceId,
        ))!;
        final l = (await h.db.saleDao.items(d.id)).single;
        final prices = h.prices();
        await prices.cambiarPrecioLinea(
          prices.preparar(
            CambiarPrecioLineaVentaBorradorCommand(
              operationId: const Uuid().v4(),
              saleId: d.id,
              saleItemId: l.id,
              expectedVersion: d.version,
              expectedDraftEventId: d.lastEventId!,
              expectedTotalMinor: d.totalMinor,
              expectedPriceSelection: 'inherit',
              action: 'set_manual',
              unitPriceMinor: 900,
            ),
          ),
        );
        await h.quantityCommands.actualizarProducto(
          ActualizarProductoBorradorCommand(saleItemId: l.id, quantity: 3),
        );
        final draft = (await h.db.saleDao.findById(d.id))!;
        final id = await h.payments.confirmar(
          ConfirmarVentaCommand(
            saleId: d.id,
            expectedDraftEventId: draft.lastEventId!,
            expectedTotalMinor: 2700,
            paymentMethod: 'transfer',
          ),
        );
        final event = (await h.history.eventById(id))!;
        final payload = VentaConfirmadaPayload.fromJson(event.payload);
        expect(payload.lines.single.consumptionMode, 'recipe');
        expect(payload.lines.single.consumptions.single.deltaAtomic, -6);
        expect(payload.lines.single.snapshot.manualPriceMetadata, isNotNull);
        expect((await h.push(url).pushPendingEvents()).synced, 1);
        final refunds = <int>[];
        for (final q in [1, 2]) {
          final p = await PrepareSaleAdjustment(h.adjustments, h.cashStore)(
            saleId: d.id,
            expectedRevision: refunds.length,
            voidSale: false,
            reason: 'S5 receta',
            action: 'refund_completed',
            reference: 'S5 transferencia',
            selections: {l.id: (quantity: q, destination: 'not_restockable')},
          );
          final command = RegistrarDevolucionVentaCommand(
            payload: DevolucionVentaRegistradaPayload.fromJson(p.toJson()),
            userId: h.context.userId,
            deviceId: h.context.deviceId,
          );
          await h.adjustments.devolver(command);
          await h.adjustments.devolver(command);
          final r = await h.push(url).pushPendingEvents();
          expect(r.rejected, 0);
          expect(r.synced, 1);
          refunds.add(p.totalMinor);
        }
        expect(refunds, [900, 1800]);
        final rows =
            jsonDecode(
                  (await http.get(
                    Uri.parse('${info['bridge']}/evidence'),
                  )).body,
                )
                as Map;
        final balance = (rows['inventory_balances'] as List).singleWhere(
          (r) => r['inventory_item_id'] == resource.resourceId,
        );
        expect(balance['quantity_on_hand_atomic'], '4');
        final movements = (rows['inventory_movements'] as List).where(
          (r) => r['inventory_item_id'] == resource.resourceId,
        );
        expect(
          movements.fold<int>(
            0,
            (n, r) => n + int.parse(r['quantity_delta_atomic'] as String),
          ),
          4,
        );
        File(
          '${File(input).parent.parent.path}/recipe-http.json',
        ).writeAsStringSync(
          const JsonEncoder.withIndent('  ').convert({
            'confirmation': event.toPushJson(),
            'refunds': refunds,
            'balance': balance,
            'movements': movements.toList(),
          }),
        );
      } finally {
        await h.dispose();
      }
    },
    skip: input == null
        ? 'Requires dedicated S5 PostgreSQL/HTTP harness'
        : false,
  );
}
