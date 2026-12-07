import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/sync/models/sync_queue_entry.dart';
import 'package:pos_flutter/application/sync/payloads/supplier_order_cancelled_payload.dart';
import 'package:pos_flutter/application/sync/payloads/supplier_order_closed_payload.dart';
import 'package:pos_flutter/application/sync/payloads/supplier_order_confirmed_payload.dart';
import 'package:pos_flutter/application/sync/payloads/supplier_order_draft_saved_payload.dart';
import 'package:pos_flutter/application/sync/payloads/supplier_order_layout_saved_payload.dart';
import 'package:pos_flutter/application/sync/payloads/supplier_receipt_confirmed_payload.dart';
import 'package:pos_flutter/presentation/pages/pantalla_principal/sync_queue_entry_description.dart';

import '../../../support/sync_queue_order_fixture.dart';

void main() {
  test('cancelación identifica pedido, proveedor, productos e importe', () {
    final d = SyncQueueEntryDescription.fromEntry(
      SyncQueueOrderFixture.entry(context: SyncQueueOrderFixture.document()),
    );
    expect(d.title, 'Cancelar pedido a «Distribuidora del Norte»');
    expect(d.details, contains('Pedido ${SyncQueueOrderFixture.orderId}'));
    expect(d.details, contains('2 pz Agua (1 litro)'));
    expect(d.details, contains(r'$30.00 MXN'));
    expect(d.details, contains('Entrega del lunes'));
    expect(d.details, isNot(contains('supplier_order')));
  });

  test(
    'todos los tipos ingleses conocidos tienen acción en español aun con JSON inválido',
    () {
      for (final (type, action) in [
        (SupplierOrderCancelledPayload.eventType, 'Cancelar pedido'),
        (SupplierOrderClosedPayload.eventType, 'Cerrar faltantes del pedido'),
        (SupplierOrderConfirmedPayload.eventType, 'Confirmar pedido'),
        (
          SupplierOrderDraftSavedPayload.eventType,
          'Guardar borrador de pedido',
        ),
        (
          SupplierOrderLayoutSavedPayload.eventType,
          'Reordenar productos del proveedor',
        ),
        (
          SupplierReceiptConfirmedPayload.eventType,
          'Confirmar recepción del pedido',
        ),
      ]) {
        final d = SyncQueueEntryDescription.fromEntry(_entry(type, '{invalid'));
        expect(d.title, action);
        expect(d.details, contains('Pedido pedido-123'));
        expect(d.title, isNot(contains('supplier')));
      }
    },
  );

  test(
    'no inventa contexto de un pedido sin antecedente y conserva su identificación',
    () {
      final d = SyncQueueEntryDescription.fromEntry(
        SyncQueueOrderFixture.entry(),
      );
      expect(d.title, 'Cancelar pedido');
      expect(d.details, contains(SyncQueueOrderFixture.orderId));
      expect(d.details, contains('no disponibles en el historial local'));
      expect(d.details, isNot(contains(SyncQueueOrderFixture.supplierName)));
    },
  );

  test(
    'tipo desconocido no filtra nombres técnicos a la etiqueta de negocio',
    () {
      final d = SyncQueueEntryDescription.fromEntry(
        _entry('new_internal_operation', '{}'),
      );
      expect(d.title, 'Cambio de registro');
      expect(d.details, contains('pedido-123'));
    },
  );
}

SyncQueueEntry _entry(String type, String payload) => SyncQueueEntry(
  eventId: 'event',
  eventType: type,
  aggregateType: SupplierOrderDraftSavedPayload.aggregateType,
  aggregateId: 'pedido-123',
  createdAtLocal: DateTime(2026),
  localSequence: 1,
  deliveryStatus: 'pending',
  applicationStatus: 'applied',
  payloadJson: payload,
);
