import 'dart:convert';

import 'package:pos_flutter/application/sync/models/sync_queue_entry.dart';
import 'package:pos_flutter/application/sync/payloads/supplier_order_cancelled_payload.dart';
import 'package:pos_flutter/application/sync/payloads/supplier_order_confirmed_payload.dart';
import 'package:pos_flutter/application/sync/payloads/supplier_order_draft_saved_payload.dart';

/// Historia documental mínima; no necesita proyecciones ni un servidor.
class SyncQueueOrderFixture {
  static const orderId = '10000000-0000-4000-8000-000000000001';
  static const supplierId = '10000000-0000-4000-8000-000000000002';
  static const draftEventId = '10000000-0000-4000-8000-000000000003';
  static const confirmedEventId = '10000000-0000-4000-8000-000000000004';
  static const cancelledEventId = '10000000-0000-4000-8000-000000000005';
  static const supplierName = 'Distribuidora del Norte';

  static SupplierOrderDraftSavedPayload document({
    String name = supplierName,
    String? baseEventId,
  }) => SupplierOrderDraftSavedPayload.fromJson({
    'contract_version': 1,
    'order_id': orderId,
    'base_event_id': baseEventId,
    'supplier_id': supplierId,
    'supplier_name_snapshot': name,
    'supplier_phone_snapshot': null,
    'currency': 'MXN',
    'occurred_at_ms': 1796659200000,
    'notes': 'Entrega del lunes',
    'total_minor': 3000,
    'items': [
      {
        'id': '20000000-0000-4000-8000-000000000001',
        'variant_id': '20000000-0000-4000-8000-000000000002',
        'inventory_item_id': '20000000-0000-4000-8000-000000000003',
        'unit_id': '20000000-0000-4000-8000-000000000004',
        'product_name_snapshot': 'Agua',
        'variant_name_snapshot': '1 litro',
        'dimension': 'count',
        'unit_code_snapshot': 'pz',
        'unit_symbol_snapshot': 'pz',
        'unit_atomic_factor': 1,
        'reference_quantity_atomic': 1,
        'quantity_atomic': 2,
        'quoted_price_minor': 1500,
        'total_minor': 3000,
      },
    ],
  });

  static SupplierOrderConfirmedPayload confirmed() =>
      SupplierOrderConfirmedPayload.fromJson({
        ...document().toJson(),
        'base_event_id': draftEventId,
      });

  static SupplierOrderCancelledPayload cancelled({
    String base = confirmedEventId,
  }) => SupplierOrderCancelledPayload.fromJson({
    'contract_version': 1,
    'order_id': orderId,
    'base_event_id': base,
    'occurred_at_ms': 1796659260000,
  });

  static SyncQueueEntry entry({SupplierOrderDraftSavedPayload? context}) =>
      SyncQueueEntry(
        eventId: cancelledEventId,
        eventType: SupplierOrderCancelledPayload.eventType,
        aggregateType: SupplierOrderCancelledPayload.aggregateType,
        aggregateId: orderId,
        createdAtLocal: DateTime(2026, 12, 7),
        localSequence: 3,
        deliveryStatus: 'pending',
        applicationStatus: 'applied',
        payloadJson: jsonEncode(cancelled().toJson()),
        supplierOrderDocument: context,
      );
}
