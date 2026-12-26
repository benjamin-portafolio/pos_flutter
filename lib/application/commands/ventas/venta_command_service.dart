import '../../../domain/ventas/card_payment.dart';
import '../../../domain/ventas/cash_rounding.dart';
import '../../sync/cash_rounding_availability.dart';
import '../../sync/card_payment_availability.dart';
import 'sale_draft_changed_exception.dart';
import '../caja/caja_command_service.dart';
import '../../sync/projections/cliente_projection_store.dart';
import 'package:uuid/uuid.dart';
import '../../../domain/articulos/sale_configuration.dart';
import '../../../domain/ventas/sale_status.dart';
import '../../sync/local_event_store.dart';
import '../../sync/models/sync_event.dart';
import '../../sync/payloads/confirmed_sale_line.dart';
import '../../sync/payloads/sale_consumption.dart';
import '../../sync/payloads/venta_confirmada_payload.dart';
import '../../sync/projections/sale_draft_projection_store.dart';
import '../../sync/projections/producto_projection_store.dart';
import '../../sync/projections/inventory_projection_store.dart';
import '../local_command_context.dart';
import 'confirmar_venta_command.dart';
import '../customer_cards/customer_loyalty_command_service.dart';

class VentaCommandService {
  VentaCommandService({
    required this.drafts,
    required this.products,
    required this.inventory,
    required this.events,
    required this.context,
    this.cash,
    this.clientes,
    this.loyalty,
    this.cardAvailability,
    this.roundingAvailability,
  });
  final SaleDraftProjectionStore drafts;
  final ProductoProjectionStore products;
  final InventoryProjectionStore inventory;
  final LocalEventStore events;
  final LocalCommandContext context;
  final CajaCommandService? cash;
  final ClienteProjectionStore? clientes;
  final CustomerLoyaltyCommandService? loyalty;
  final CardPaymentAvailability? cardAvailability;
  final CashRoundingAvailability? roundingAvailability;
  final _uuid = const Uuid();

  Future<String> confirmar(
    ConfirmarVentaCommand command,
  ) => drafts.atomic(() async {
    final sale = await drafts.findById(command.saleId);
    if (sale == null ||
        !sale.active ||
        sale.status != SaleStatus.borrador ||
        sale.userId != context.userId ||
        sale.deviceId != context.deviceId ||
        sale.lastEventId != command.expectedDraftEventId ||
        (command.expectedVersion != null &&
            sale.version != command.expectedVersion) ||
        sale.totalMinor != command.expectedTotalMinor) {
      throw SaleDraftChangedException();
    }
    final selectedCustomerId = command.clienteId;
    final cliente = selectedCustomerId == null
        ? null
        : await clientes?.findById(selectedCustomerId);
    if ((selectedCustomerId != null &&
            (cliente == null ||
                !cliente.active ||
                cliente.createdEventId == null)) ||
        (command.paymentMethod == 'credit' && cliente == null)) {
      throw StateError('Selecciona un cliente activo para la venta.');
    }
    final lines = <ConfirmedSaleLine>[];
    final dependencies = <String>{
      if (cliente?.createdEventId != null) cliente!.createdEventId!,
    };
    for (final item in await drafts.items(sale.id)) {
      if (!item.active) continue;
      final variant = await products.findVariantById(item.snapshot.variantId);
      final product = variant == null
          ? null
          : await products.findProductById(variant.productoId);
      if (variant == null ||
          !variant.active ||
          product == null ||
          !product.active) {
        throw StateError(
          'Un artículo ya no está disponible. Revisa el borrador; se conserva sin cobrar.',
        );
      }
      if (item.snapshot.consumptionConfigurationKey != null &&
          item.snapshot.consumptionConfigurationKey !=
              await products.consumptionConfigurationKey(variant.id)) {
        throw StateError(
          'El consumo del artículo cambió. Revisa y vuelve a capturar el borrador antes de cobrar.',
        );
      }
      final state = await products.snapshot(product.id);
      final config = state.saleConfiguration;
      final unit = config is MeasuredSaleConfiguration
          ? await inventory.findUnitById(config.saleUnitId)
          : null;
      if ((config is MeasuredSaleConfiguration) !=
              (item.snapshot.saleMode == 'measured') ||
          config.priceReferenceQuantityAtomic !=
              item.snapshot.priceReferenceQuantityAtomic ||
          (unit != null &&
              (!unit.active ||
                  unit.atomicFactor != item.snapshot.unitAtomicFactor))) {
        throw StateError(
          'La configuración del artículo cambió. Revisa el borrador.',
        );
      }
      final v = state.variantes.singleWhere((v) => v.id == variant.id);
      final mode = v.inventoryItemId != null
          ? 'direct'
          : v.componentesReceta.isNotEmpty
          ? 'recipe'
          : 'none';
      final components = <String, int>{
        if (v.inventoryItemId != null) v.inventoryItemId!: 1,
        for (final c in v.componentesReceta)
          c.inventoryItemId: c.quantityAtomic,
      };
      final consumption = <SaleConsumption>[];
      for (final entry in components.entries) {
        final resource = await inventory.findItemById(entry.key);
        if (resource == null || !resource.active) {
          throw StateError(
            'Un recurso ya no está disponible. Revisa el borrador.',
          );
        }
        if (resource.createdEventId != null) {
          dependencies.add(resource.createdEventId!);
        }
        final delta = -SaleConsumption.rounded(
          entry.value,
          item.snapshot.quantity ?? item.snapshot.measuredQuantityAtomic!,
          mode == 'recipe'
              ? item.snapshot.priceReferenceQuantityAtomic ?? 1
              : 1,
        );
        consumption.add(
          SaleConsumption(
            inventoryItemId: entry.key,
            componentAtomic: entry.value,
            deltaAtomic: delta,
            movementId: delta == 0 ? null : _uuid.v4(),
          ),
        );
      }
      final configEvent = variant.lastEventId ?? variant.createdEventId;
      if (configEvent == null) {
        throw StateError('Falta trazabilidad del artículo.');
      }
      dependencies.add(configEvent);
      if (item.snapshot.priceConfigurationEventId case final priceEvent?) {
        dependencies.add(priceEvent);
      }
      lines.add(
        ConfirmedSaleLine(
          id: item.id,
          productId: product.id,
          configurationEventId: configEvent,
          snapshot: item.snapshot,
          consumptionMode: mode,
          saleUnitId: config is MeasuredSaleConfiguration
              ? config.saleUnitId
              : null,
          consumptions: consumption,
        ),
      );
    }
    final credit = command.paymentMethod == 'credit';
    if (credit && command.receivedMinor != null && command.receivedMinor != 0) {
      throw const FormatException('Una venta a crédito no recibe efectivo.');
    }
    CardPayment? cardPayment;
    if (command.paymentMethod == 'card') {
      if (cardAvailability == null || command.cardCommissionBps == null) {
        throw StateError('Configura el cobro con tarjeta antes de cobrar.');
      }
      await cardAvailability!.requireEnabled(
        command.cardCommissionBps!,
        command.cardChargeCustomer,
      );
      cardPayment = CardPayment.calculate(
        saleMinor: sale.totalMinor,
        commissionBps: command.cardCommissionBps!,
        chargeCustomer: command.cardChargeCustomer,
      );
      if (command.receivedMinor != null &&
          command.receivedMinor != cardPayment.chargedMinor) {
        throw const FormatException('Importe de tarjeta inconsistente.');
      }
    } else if (command.cardCommissionBps != null ||
        command.cardChargeCustomer) {
      throw const FormatException('Comisión exclusiva del pago con tarjeta.');
    }
    final roundingConfig = cash?.config.config;
    final int? rounding =
        command.paymentMethod == 'cash' &&
            roundingConfig?.cashEnabled == true &&
            roundingConfig?.cashRoundingEnabled == true
        ? CashRounding.adjustment(sale.totalMinor)
        : null;
    if (command.expectedCashRoundingMinor != rounding) {
      throw StateError(
        'Cambió la configuración de redondeo. Revisa el cobro antes de confirmar.',
      );
    }
    if (rounding != null) {
      if (roundingAvailability == null) {
        throw StateError('No se pudo acreditar el soporte de redondeo.');
      }
      await roundingAvailability!.requireServerSupport();
      if (!identical(roundingConfig, cash?.config.config)) {
        throw StateError('Cambió la configuración. Revisa el cobro.');
      }
    }
    final cashAmount = sale.totalMinor + (rounding ?? 0);
    final received = credit
        ? 0
        : cardPayment?.chargedMinor ?? command.receivedMinor ?? cashAmount;
    final payload = VentaConfirmadaPayload(
      cardPayment: cardPayment,
      cashRoundingMinor: rounding,
      loyalty: await loyalty?.snapshot(sale.id, cliente?.id),
      cash: await cash?.binding(
        method: command.paymentMethod,
        amountMinor: cashAmount,
      ),
      pricingContractVersion: sale.pricingContractVersion ?? 2,
      pricingMode: sale.pricingMode ?? 'normal',
      paymentId: credit ? null : _uuid.v4(),
      paymentMethod: command.paymentMethod,
      paymentReference: VentaConfirmadaPayload.normalizeReference(
        command.paymentReference,
      ),
      occurredAtMs: credit ? DateTime.now().millisecondsSinceEpoch : null,
      clienteId: cliente?.id,
      clienteEventId: cliente?.createdEventId,
      clienteNombre: cliente?.nombre,
      totalMinor: sale.totalMinor,
      receivedMinor: received,
      changeMinor: credit || cardPayment != null ? 0 : received - cashAmount,
      currency: 'MXN',
      lines: lines,
      dependencyEventIds: dependencies.toList(),
    );
    final refs = payload.refs(sale.id);
    if (context.userId.trim().isEmpty ||
        context.deviceId.trim().isEmpty ||
        refs.any((r) => r.refId.trim().isEmpty)) {
      throw StateError('Contexto o referencias inválidos.');
    }
    final eventId = _uuid.v4();
    await events.appendAndApply(
      SyncEvent(
        eventId: eventId,
        aggregateType: VentaConfirmadaPayload.aggregateType,
        aggregateId: sale.id,
        eventType: VentaConfirmadaPayload.eventType,
        deviceId: context.deviceId,
        userId: context.userId,
        createdAtLocal: DateTime.now(),
        baseVersion: 1,
        payload: payload.toJson(),
      ),
      refs: refs,
    );
    return eventId;
  });
}
