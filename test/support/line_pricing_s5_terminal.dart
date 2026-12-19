import 'dart:io';
import 'package:drift/native.dart';
import 'package:pos_flutter/application/commands/local_command_context.dart';
import 'package:pos_flutter/application/commands/clientes/cliente_command_service.dart';
import 'package:pos_flutter/application/commands/customer_cards/customer_card_command_service.dart';
import 'package:pos_flutter/application/commands/customer_cards/customer_loyalty_command_service.dart';
import 'package:pos_flutter/application/commands/ventas/precio_linea_venta_borrador_command_service.dart';
import 'package:pos_flutter/application/commands/ventas/venta_borrador_command_service.dart';
import 'package:pos_flutter/application/commands/ventas/venta_command_service.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/sync/event_processor.dart';
import 'package:pos_flutter/application/sync/handlers/precio_linea_venta_borrador_cambiado_event_handler.dart';
import 'package:pos_flutter/application/sync/handlers/venta_borrador_actualizado_event_handler.dart';
import 'package:pos_flutter/application/sync/line_pricing_availability.dart';
import 'package:pos_flutter/application/sync/payloads/precio_linea_venta_borrador_cambiado_payload.dart';
import 'package:pos_flutter/application/sync/payloads/producto_actualizado_borrador_payload.dart';
import 'package:pos_flutter/application/sync/supplier_replenishment_availability.dart';
import 'package:pos_flutter/application/sync/sync_endpoint_config.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/drift/drift_local_event_store.dart';
import 'package:pos_flutter/data/local/sync/sync_capability_file_store.dart';
import 'package:pos_flutter/data/repositories/unidad_inventario_repository_impl.dart';
import 'variant_tracking_harness.dart';

/// Logical terminal with production services and its own SQLite/identity/cache.
class LinePricingS5Terminal extends VariantTrackingHarness {
  LinePricingS5Terminal(this.directory, String device, String url)
    : endpoint = SyncEndpointConfig(initialBaseUrl: url),
      super(
        mode: AppMode.serverSync,
        isolatedSyncHarness: true,
        context: LocalCommandContext(deviceId: device, userId: 's5-owner'),
        database: AppDatabase.forTesting(
          NativeDatabase(File('${directory.path}/$device.sqlite')),
        ),
      );
  final Directory directory;
  final SyncEndpointConfig endpoint;
  late final capabilities = SyncCapabilityFileStore(
    directoryProvider: () async => directory,
  );
  late final edits = DriftLocalEventStore(
    db: db,
    eventDao: db.eventDao,
    eventRefDao: db.eventRefDao,
    appConfigController: config,
    eventProcessor: EventProcessor(
      handlers: {
        PrecioLineaVentaBorradorCambiadoPayload.eventType:
            PrecioLineaVentaBorradorCambiadoEventHandler(db.saleDao).apply,
        ProductoActualizadoBorradorPayload.eventType:
            VentaBorradorActualizadoEventHandler(db.saleDao).apply,
      },
    ),
  );
  LinePricingAvailability gate({bool enabled = true, bool readers = true}) =>
      LinePricingAvailability(
        config: config,
        endpoint: endpoint,
        store: capabilities,
        editsEnabled: enabled,
        allReadersAccredited: readers,
      );
  PrecioLineaVentaBorradorCommandService prices({bool enabled = true}) =>
      PrecioLineaVentaBorradorCommandService(
        store: db.saleDao,
        events: edits,
        context: context,
        availability: gate(enabled: enabled),
      );
  late final quantityCommands = VentaBorradorCommandService(
    store: db.saleDao,
    products: products,
    units: UnidadInventarioRepositoryImpl(unitDao: db.unitDao),
    events: edits,
    context: context,
  );
  late final clients = ClienteCommandService(
    eventStore: events,
    clienteProjectionStore: clientes,
    commandContext: context,
  );
  late final compatibility = SupplierReplenishmentAvailability(
    config: config,
    endpoint: endpoint,
    store: capabilities,
  );
  late final cardCommands = CustomerCardCommandService(
    store: cards,
    events: events,
    context: context,
    availability: compatibility,
    history: history,
  );
  late final loyaltyCommands = CustomerLoyaltyCommandService(
    store: loyalty,
    cards: cards,
    clientes: clientes,
    drafts: db.saleDao,
    events: events,
    context: context,
    availability: compatibility,
    customerCommands: clients,
  );
  late final payments = VentaCommandService(
    cash: cash,
    drafts: db.saleDao,
    products: products,
    inventory: inventory,
    events: events,
    context: context,
    clientes: clientes,
    loyalty: loyaltyCommands,
  );
  Future<void> dispose() async {
    await db.close();
    config.dispose();
  }
}
