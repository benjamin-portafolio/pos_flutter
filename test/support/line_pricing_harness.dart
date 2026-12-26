import 'package:pos_flutter/application/sync/cash_rounding_availability.dart';
import 'package:pos_flutter/application/commands/caja/caja_command_service.dart';
import 'package:pos_flutter/application/sync/handlers/cash_event_handler.dart';
import 'package:pos_flutter/application/sync/payloads/caja_abierta_payload.dart';
import 'package:pos_flutter/application/sync/payloads/caja_cerrada_payload.dart';
import 'package:pos_flutter/data/local/drift/drift_cash_projection_store.dart';
import 'package:pos_flutter/application/sync/card_payment_availability.dart';
import 'dart:convert';
import 'dart:io';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:pos_flutter/application/commands/local_command_context.dart';
import 'package:pos_flutter/application/commands/ventas/precio_linea_venta_borrador_command_service.dart';
import 'package:pos_flutter/application/commands/ventas/venta_borrador_command_service.dart';
import 'package:pos_flutter/application/commands/ventas/venta_command_service.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/config/app_config_controller.dart';
import 'package:pos_flutter/application/sync/event_processor.dart';
import 'package:pos_flutter/application/sync/handlers/precio_linea_venta_borrador_cambiado_event_handler.dart';
import 'package:pos_flutter/application/sync/handlers/tarifa_venta_borrador_cambiada_event_handler.dart';
import 'package:pos_flutter/application/sync/handlers/venta_borrador_event_handler.dart';
import 'package:pos_flutter/application/sync/handlers/venta_borrador_actualizado_event_handler.dart';
import 'package:pos_flutter/application/sync/handlers/venta_borrador_eliminado_event_handler.dart';
import 'package:pos_flutter/application/sync/handlers/venta_borrador_limpiada_event_handler.dart';
import 'package:pos_flutter/application/sync/handlers/venta_confirmada_event_handler.dart';
import 'package:pos_flutter/application/sync/line_pricing_availability.dart';
import 'package:pos_flutter/application/sync/models/sync_event.dart';
import 'package:pos_flutter/application/sync/payloads/precio_linea_venta_borrador_cambiado_payload.dart';
import 'package:pos_flutter/application/sync/payloads/tarifa_venta_borrador_cambiada_payload.dart';
import 'package:pos_flutter/application/sync/payloads/producto_agregado_borrador_payload.dart';
import 'package:pos_flutter/application/sync/payloads/producto_actualizado_borrador_payload.dart';
import 'package:pos_flutter/application/sync/payloads/producto_eliminado_borrador_payload.dart';
import 'package:pos_flutter/application/sync/payloads/venta_borrador_limpiada_payload.dart';
import 'package:pos_flutter/application/sync/payloads/venta_confirmada_payload.dart';
import 'package:pos_flutter/application/sync/payloads/sale_item_snapshot.dart';
import 'package:pos_flutter/application/sync/projections/sale_projection.dart';
import 'package:pos_flutter/application/sync/projections/sale_item_projection.dart';
import 'package:pos_flutter/application/sync/sync_capability_store.dart';
import 'package:pos_flutter/application/sync/sync_endpoint_config.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/drift/drift_local_event_store.dart';
import 'package:pos_flutter/data/local/drift/drift_producto_projection_store.dart';
import 'package:pos_flutter/data/local/drift/drift_inventory_projection_store.dart';
import 'package:pos_flutter/data/local/drift/drift_confirmed_sale_store.dart';
import 'package:pos_flutter/data/repositories/sale_draft_repository_impl.dart';
import 'package:pos_flutter/data/repositories/unidad_inventario_repository_impl.dart';
import 'package:pos_flutter/domain/ventas/sale_status.dart';

Map<String, Object?> object(Object? value) =>
    Map<String, Object?>.from(value as Map);
final linePricingCases =
    (jsonDecode(
              File('contracts/line_pricing/v1.json').readAsStringSync(),
            )['cases']
            as List)
        .map(object)
        .toList();
Map<String, Object?> linePricingCase(String id) => object(
  jsonDecode(jsonEncode(linePricingCases.singleWhere((c) => c['id'] == id))),
);
String pricingId(int n) =>
    '00000000-0000-4000-8000-${n.toString().padLeft(12, '0')}';

class LinePricingHarness {
  LinePricingHarness(
    AppMode mode, {
    AppDatabase? database,
    this.withCash = false,
  }) : db = database ?? AppDatabase.forTesting(NativeDatabase.memory()),
       config = AppConfigController(AppConfig.initial.copyWith(mode: mode));
  final bool withCash;
  late final cashStore = DriftCashProjectionStore(db);
  late final cashHandler = CashEventHandler(cashStore);
  late final cash = CajaCommandService(
    store: cashStore,
    events: events,
    context: context,
    config: config,
  );
  final AppDatabase db;
  final AppConfigController config;
  final capabilities = PricingCapabilities();
  final endpoint = SyncEndpointConfig(initialBaseUrl: 'http://test');
  final context = const LocalCommandContext(
    userId: 'owner-local',
    deviceId: 'device-local',
  );
  bool failAfterProjection = false;
  bool failAfterSaleProjection = false;
  final saleId = pricingId(2),
      itemId = pricingId(3),
      productId = pricingId(1),
      variantId = pricingId(4);
  SaleDraftRepositoryImpl get repository => SaleDraftRepositoryImpl(
    saleDao: db.saleDao,
    userId: context.userId,
    deviceId: context.deviceId,
  )..selectDraft(saleId);
  LinePricingAvailability availability({
    bool enabled = true,
    bool readers = true,
    bool schema = true,
  }) => LinePricingAvailability(
    config: config,
    endpoint: endpoint,
    store: capabilities,
    editsEnabled: enabled,
    allReadersAccredited: readers,
    localReaderSchemaReady: schema,
  );
  PrecioLineaVentaBorradorCommandService prices({bool enabled = true}) =>
      PrecioLineaVentaBorradorCommandService(
        store: db.saleDao,
        events: events,
        context: context,
        availability: availability(enabled: enabled),
        clock: () =>
            DateTime.fromMillisecondsSinceEpoch(1797500000000, isUtc: true),
      );
  DriftProductoProjectionStore get products =>
      DriftProductoProjectionStore(productoDao: db.productoDao);
  VentaBorradorCommandService get drafts => VentaBorradorCommandService(
    store: db.saleDao,
    products: products,
    units: UnidadInventarioRepositoryImpl(unitDao: db.unitDao),
    events: events,
    context: context,
    drafts: repository,
  );
  VentaCommandService get sales => VentaCommandService(
    cardAvailability: CardPaymentAvailability(config, endpoint, capabilities),
    roundingAvailability: CashRoundingAvailability(
      config,
      endpoint,
      capabilities,
    ),
    cash: withCash ? cash : null,
    drafts: db.saleDao,
    products: products,
    inventory: DriftInventoryProjectionStore(
      inventoryDao: db.inventoryDao,
      unitDao: db.unitDao,
    ),
    events: events,
    context: context,
  );
  DriftLocalEventStore get events => DriftLocalEventStore(
    db: db,
    eventDao: db.eventDao,
    eventRefDao: db.eventRefDao,
    appConfigController: config,
    eventProcessor: EventProcessor(
      handlers: {
        CajaAbiertaPayload.eventType: cashHandler.apply,
        CajaCerradaPayload.eventType: cashHandler.apply,
        PrecioLineaVentaBorradorCambiadoPayload.eventType: (e) async {
          await PrecioLineaVentaBorradorCambiadoEventHandler(
            db.saleDao,
          ).apply(e);
          if (failAfterProjection) {
            throw StateError('injected after projection');
          }
        },
        TarifaVentaBorradorCambiadaPayload.eventType:
            TarifaVentaBorradorCambiadaEventHandler(db.saleDao).apply,
        ProductoAgregadoBorradorPayload.eventType: VentaBorradorEventHandler(
          db.saleDao,
        ).apply,
        ProductoActualizadoBorradorPayload.eventType:
            VentaBorradorActualizadoEventHandler(db.saleDao).apply,
        ProductoEliminadoBorradorPayload.eventType:
            VentaBorradorEliminadoEventHandler(db.saleDao).apply,
        VentaBorradorLimpiadaPayload.eventType:
            VentaBorradorLimpiadaEventHandler(db.saleDao).apply,
        VentaConfirmadaPayload.eventType: (event) async {
          await VentaConfirmadaEventHandler(
            DriftConfirmedSaleStore(db),
            cash: withCash ? cashHandler : null,
          ).apply(event);
          if (failAfterSaleProjection) {
            throw StateError('injected after sale');
          }
        },
      },
    ),
  );
  Future<void> catalog() async {
    await db
        .into(db.products)
        .insert(
          ProductsCompanion.insert(
            id: productId,
            name: 'Artículo por pieza',
            createdEventId: Value(pricingId(5)),
          ),
        );
    await db
        .into(db.productVariants)
        .insert(
          ProductVariantsCompanion.insert(
            id: variantId,
            productId: productId,
            salePriceMinor: 2500,
            offerPriceMinor: const Value(2000),
            standardCostMinor: const Value(1000),
            sortOrder: 0,
            createdEventId: Value(pricingId(5)),
          ),
        );
    capabilities.values[endpoint.baseUrl] = [
      'offer_pricing_v2',
      'line_pricing_v1',
    ];
  }

  Future<void> seed({
    SaleItemSnapshot? snapshot,
    int version = 7,
    int? header,
    String mode = 'normal',
    int? total,
    String? lineId,
    bool active = true,
    bool lineActive = true,
    SaleStatus status = SaleStatus.borrador,
    String? user,
    String? device,
    String? lastEvent,
  }) async {
    final s =
        snapshot ??
        SaleItemSnapshot.fromJson(
          object(linePricingCase('V2-normal')['input']),
        );
    await db.saleDao.saveSale(
      SaleProjection(
        id: saleId,
        active: active,
        version: version,
        createdEventId: pricingId(50),
        lastEventId: lastEvent ?? pricingId(60),
        lastServerSequence: null,
        userId: user ?? context.userId,
        deviceId: device ?? context.deviceId,
        status: status,
        totalMinor: total ?? s.totalMinor,
        pricingContractVersion: header ?? s.priceSnapshotVersion,
        pricingMode: mode,
        createdAtLocal: DateTime.utc(2026),
        updatedAtLocal: DateTime.utc(2026),
      ),
    );
    await db.saleDao.saveItem(
      SaleItemProjection(
        id: lineId ?? itemId,
        active: lineActive,
        version: 4,
        createdEventId: pricingId(51),
        lastEventId: pricingId(60),
        lastServerSequence: null,
        saleId: saleId,
        sortOrder: 0,
        snapshot: s,
      ),
    );
    final extra = (total ?? s.totalMinor) - (lineActive ? s.totalMinor : 0);
    if (extra > 0) {
      final sibling = SaleItemSnapshot.fromJson({
        ...object(linePricingCase('V2-normal')['input']),
        'quantity': 1,
        'unit_price_minor': extra,
        'normal_price_minor_snapshot': extra,
        'offer_price_minor_snapshot': null,
      });
      await db.saleDao.saveItem(
        SaleItemProjection(
          id: pricingId(90),
          active: true,
          version: 3,
          createdEventId: pricingId(52),
          lastEventId: pricingId(60),
          lastServerSequence: null,
          saleId: saleId,
          sortOrder: 1,
          snapshot: sibling,
        ),
      );
    }
  }

  Future<SyncEvent> event(String id) async =>
      (await db.saleDao.appliedLocalEvent(id))!;
  Future<Map<String, Object?>> state() async => {
    for (final table in [
      'sales',
      'sale_items',
      'events',
      'event_refs',
      'sale_payments',
      'inventory_movements',
    ])
      table: (await db.customSelect('SELECT * FROM $table').get())
          .map((r) => r.data)
          .toList(),
  };
  Future<void> close() async {
    await db.close();
    config.dispose();
  }
}

class PricingCapabilities extends SyncCapabilityStore {
  final values = <String, List<String>>{};
  int reads = 0;
  bool throwOnRead = false;
  @override
  Future<List<String>?> read(String endpoint) async {
    reads++;
    if (throwOnRead) throw StateError('standalone read');
    return values[endpoint];
  }

  @override
  Future<void> write(String endpoint, List<String> capabilities) async {
    values[endpoint] = capabilities;
  }
}
