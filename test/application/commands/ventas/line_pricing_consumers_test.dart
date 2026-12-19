import 'package:drift/drift.dart' hide isNull, isNotNull;
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/commands/local_command_context.dart';
import 'package:pos_flutter/application/commands/cotizaciones/recuperar_cotizacion_command.dart';
import 'package:pos_flutter/application/commands/ventas/agregar_producto_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/cambiar_precio_linea_venta_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/confirmar_venta_command.dart';
import 'package:pos_flutter/application/commands/ventas/limpiar_venta_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/precio_linea_venta_borrador_command_service.dart';
import 'package:pos_flutter/application/commands/ventas/venta_command_service.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/config/app_config_controller.dart';
import 'package:pos_flutter/application/sync/event_processor.dart';
import 'package:pos_flutter/application/sync/handlers/precio_linea_venta_borrador_cambiado_event_handler.dart';
import 'package:pos_flutter/application/sync/line_pricing_availability.dart';
import 'package:pos_flutter/application/sync/payloads/cotizacion_guardada_payload.dart';
import 'package:pos_flutter/application/sync/payloads/precio_linea_venta_borrador_cambiado_payload.dart';
import 'package:pos_flutter/application/sync/payloads/venta_confirmada_payload.dart';
import 'package:pos_flutter/application/sync/sync_endpoint_config.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/drift/drift_local_event_store.dart';
import 'package:pos_flutter/data/repositories/confirmed_sale_repository_impl.dart';
import 'package:pos_flutter/presentation/pages/informes/models/report_period.dart';
import 'package:pos_flutter/presentation/pages/informes/models/sales_reports_calculator.dart';
import '../../../support/line_pricing_harness.dart';
import '../../../support/loyalty_redemption_harness.dart';
import '../../../support/quotation_harness.dart';

PrecioLineaVentaBorradorCommandService _prices(
  AppDatabase db,
  AppConfigController config,
  LocalCommandContext context,
) {
  final endpoint = SyncEndpointConfig(initialBaseUrl: 'http://isolated');
  final caps = PricingCapabilities()
    ..values[endpoint.baseUrl] = ['offer_pricing_v2', 'line_pricing_v1'];
  return PrecioLineaVentaBorradorCommandService(
    store: db.saleDao,
    context: context,
    // Hora con fracción: se prepara una sola fecha representable en Events.
    clock: () =>
        DateTime.fromMillisecondsSinceEpoch(1797500000123, isUtc: true),
    availability: LinePricingAvailability(
      config: config,
      endpoint: endpoint,
      store: caps,
      editsEnabled: true,
      allReadersAccredited: true,
    ),
    events: DriftLocalEventStore(
      db: db,
      eventDao: db.eventDao,
      eventRefDao: db.eventRefDao,
      appConfigController: config,
      eventProcessor: EventProcessor(
        handlers: {
          PrecioLineaVentaBorradorCambiadoPayload.eventType:
              PrecioLineaVentaBorradorCambiadoEventHandler(db.saleDao).apply,
        },
      ),
    ),
  );
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final mode in AppMode.values) {
    for (final method in ['cash', 'credit']) {
      for (final price in [500, 800, 1500, 1200]) {
        test(
          '${mode.name} $method manual $price: crédito, puntos y margen desde cobro real',
          () async {
            final h = LoyaltyRedemptionHarness(mode: mode);
            try {
              await h.prepare(); // normal $10, costo histórico $6.
              final unknownCost = price == 1200;
              final variantId = unknownCost
                  ? (await h.create(
                      tracked: false,
                      name: 'Sin costo',
                    )).variantId
                  : h.variantId;
              await h.drafts.agregar(
                AgregarProductoBorradorCommand(variantId: variantId),
              );
              final draft = (await h.db.saleDao.findDraft(
                h.context.userId,
                h.context.deviceId,
              ))!;
              final line = (await h.db.saleDao.items(draft.id)).single;
              final service = _prices(h.db, h.config, h.context);
              final intent = service.preparar(
                CambiarPrecioLineaVentaBorradorCommand(
                  operationId: pricingId(400),
                  saleId: draft.id,
                  saleItemId: line.id,
                  expectedVersion: draft.version,
                  expectedDraftEventId: draft.lastEventId!,
                  expectedTotalMinor: draft.totalMinor,
                  expectedPriceSelection: 'inherit',
                  action: 'set_manual',
                  unitPriceMinor: price,
                ),
              );
              expect(intent.changedAtMs, 1797500000000);
              final result = await service.cambiarPrecioLinea(intent);
              expect(
                (await service.cambiarPrecioLinea(intent)).toJson(),
                result.toJson(),
              );
              final current = (await h.db.saleDao.findById(draft.id))!;
              final confirm = ConfirmarVentaCommand(
                saleId: current.id,
                expectedDraftEventId: current.lastEventId!,
                expectedVersion: current.version,
                expectedTotalMinor: current.totalMinor,
                clienteId: h.customerId,
                paymentMethod: method,
              );
              final sales = VentaCommandService(
                drafts: h.db.saleDao,
                products: h.products,
                inventory: h.inventory,
                events: h.events,
                context: h.context,
                clientes: h.clientes,
                loyalty: h.loyaltyCommands,
              );
              await sales.confirmar(confirm);
              final row = (await h.db.select(h.db.events).get()).singleWhere(
                (e) => e.eventType == VentaConfirmadaPayload.eventType,
              );
              final event = (await h.db.saleDao.appliedLocalEvent(
                row.eventId,
              ))!;
              final sale = ConfirmedSaleRepositoryImpl.fromEvent(event);
              expect(sale.totalMinor, price);
              expect(
                sale.items.single.standardCostMinor,
                unknownCost ? null : 600,
              );
              expect(
                sale.items.single.manualPriceMetadata!.changedAtMs,
                intent.changedAtMs,
              );
              expect(
                SalesReportsCalculator.grossProfit(
                  ReportPeriod.day(sale.createdAt),
                  [sale],
                ).profitMinor,
                BigInt.from(unknownCost ? 0 : price - 600),
              );
              final movements = await h.db.select(h.db.loyaltyMovements).get();
              final expected =
                  BigInt.from(!unknownCost && price > 600 ? price - 600 : 0) *
                  BigInt.from(1000000);
              expect(
                movements.fold(
                  BigInt.zero,
                  (n, m) => n + BigInt.parse(m.pointsAtoms),
                ),
                expected,
              );
              if (method == 'credit') {
                final charge =
                    (await h.db.select(h.db.creditSales).get()).single;
                expect(charge.amountMinor.abs(), price);
              }
            } finally {
              await h.db.close();
              await h.config.dispose();
            }
          },
        );
      }
    }
    for (final selection in ['normal', 'offer', 'manual']) {
      test(
        '${mode.name} cotización desde $selection conserva cantidad sin guardar excepción como tarifa',
        () async {
          final h = QuotationHarness(mode: mode);
          try {
            await h.seed();
            // Activar oferta individual desde normal; normal fijo desde una manual previa.
            await h.db.productoDao.actualizarVariante(
              QuotationHarness.directId,
              const ProductVariantsCompanion(offerPriceMinor: Value(2000)),
            );
            await h.drafts.agregar(
              AgregarProductoBorradorCommand(
                variantId: QuotationHarness.directId,
              ),
            );
            await h.drafts.agregar(
              AgregarProductoBorradorCommand(
                variantId: QuotationHarness.directId,
              ),
            );
            final service = _prices(h.db, h.config, h.context);
            Future<void> change(String action, int? price, int n) async {
              final draft = (await h.db.saleDao.findDraft(
                h.context.userId,
                h.context.deviceId,
              ))!;
              final line = (await h.db.saleDao.items(draft.id)).single;
              await service.cambiarPrecioLinea(
                service.preparar(
                  CambiarPrecioLineaVentaBorradorCommand(
                    operationId: pricingId(n),
                    saleId: draft.id,
                    saleItemId: line.id,
                    expectedVersion: draft.version,
                    expectedDraftEventId: draft.lastEventId!,
                    expectedTotalMinor: draft.totalMinor,
                    expectedPriceSelection: line.snapshot.priceSelection!,
                    action: action,
                    unitPriceMinor: price,
                  ),
                ),
              );
            }

            if (selection == 'normal') await change('set_manual', 2300, 501);
            await change(
              'set_$selection',
              selection == 'manual' ? 2300 : null,
              502,
            );
            final saved = await h.service().guardar(await h.intent());
            final q = (await h.db.quotationDao.findById(saved.quotationId))!;
            final event = (await h.db.quotationDao.findEventById(
              saved.eventId,
            ))!;
            final payload = CotizacionGuardadaPayload.fromJson(event.payload);
            final json = payload.lines.single.selection.toJson();
            expect(json.containsKey('unit_price_minor'), isFalse);
            expect(json.containsKey('price_selection'), isFalse);
            expect(json.containsKey('manual_price_metadata'), isFalse);
            expect(json['quantity'], 2);
            await h.db.productoDao.actualizarVariante(
              QuotationHarness.directId,
              const ProductVariantsCompanion(salePriceMinor: Value(9000)),
            );
            final original = (await h.db.saleDao.findDraft(
              h.context.userId,
              h.context.deviceId,
            ))!;
            await h.drafts.limpiar(
              LimpiarVentaBorradorCommand(
                saleId: original.id,
                expectedDraftEventId: original.lastEventId,
              ),
            );
            final recovered = await h.service().recuperar(
              RecuperarCotizacionCommand(
                quotationId: q.id,
                expectedQuotationEventId: q.lastEventId!,
              ),
            );
            final line = (await h.db.saleDao.items(recovered.saleId)).single;
            expect(line.snapshot.quantity, 2);
            expect(line.snapshot.unitPriceMinor, 9000);
            expect(line.snapshot.priceSelection, 'inherit');
            expect(line.snapshot.manualPriceMetadata, isNull);
          } finally {
            await h.dispose();
          }
        },
      );
    }
  }
}
