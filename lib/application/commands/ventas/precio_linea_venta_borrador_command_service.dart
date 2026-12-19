import '../../../domain/ventas/sale_status.dart';
import '../../sync/applied_local_event_reader.dart';
import '../../sync/line_pricing_availability.dart';
import '../../sync/local_event_store.dart';
import '../../sync/local_pricing_event_identity.dart';
import '../../sync/models/sync_event.dart';
import '../../sync/payloads/manual_price_metadata.dart';
import '../../sync/payloads/precio_linea_venta_borrador_cambiado_payload.dart';
import '../../sync/payloads/sale_item_snapshot.dart';
import '../../sync/projections/sale_draft_projection_store.dart';
import '../local_command_context.dart';
import 'cambiar_precio_linea_venta_borrador_command.dart';
import 'cambio_precio_linea_intent.dart';
import 'cambio_precio_linea_result.dart';

class PrecioLineaVentaBorradorCommandService {
  PrecioLineaVentaBorradorCommandService({
    required this.store,
    required this.events,
    required this.context,
    required this.availability,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;
  final SaleDraftProjectionStore store;
  final LocalEventStore events;
  final LocalCommandContext context;
  final LinePricingAvailability availability;
  final DateTime Function() clock;

  CambioPrecioLineaIntent preparar(
    CambiarPrecioLineaVentaBorradorCommand command,
  ) => CambioPrecioLineaIntent(
    command: command,
    context: context,
    // Drift Events guarda DateTime en segundos. Fijar una fecha representable
    // antes de construir evidencia/sobre permite recuperar el intento exacto.
    // El contrato sigue expresándola en ms; nunca se vuelve a fechar el retry.
    changedAtMs: (clock().millisecondsSinceEpoch ~/ 1000) * 1000,
  );

  Future<CambioPrecioLineaResult> cambiarPrecioLinea(
    CambioPrecioLineaIntent intent,
  ) => store.atomic(() async {
    // Forma/contexto antes de consultar la operación; base después del retry aplicado.
    final frozen = CambioPrecioLineaIntent.fromJson(intent.toJson());
    final c = frozen.command;
    if (frozen.userId != context.userId ||
        frozen.deviceId != context.deviceId) {
      throw StateError('El contexto de la operación cambió.');
    }
    final applied = await (store as AppliedLocalEventReader).appliedLocalEvent(
      c.operationId,
    );
    if (applied != null) {
      if (applied.eventType !=
              PrecioLineaVentaBorradorCambiadoPayload.eventType ||
          applied.aggregateType !=
              PrecioLineaVentaBorradorCambiadoPayload.aggregateType) {
        throw StateError('Identidad de operación reutilizada.');
      }
      final p = PrecioLineaVentaBorradorCambiadoPayload.fromJson(
        applied.payload,
      );
      p.validateEvent(applied);
      final original = {
        'operation_id': applied.eventId,
        'sale_id': applied.aggregateId,
        'sale_item_id': p.saleItemId,
        'expected_version': applied.baseVersion,
        'expected_draft_event_id': p.expectedDraftEventId,
        'expected_total_minor': p.previousTotalMinor,
        'expected_price_selection': p.expectedPriceSelection,
        'action': p.action,
        'user_id': applied.userId,
        'device_id': applied.deviceId,
        'changed_at_ms': applied.createdAtLocal.millisecondsSinceEpoch,
        if (p.action == 'set_manual') ...{
          'unit_price_minor': p.after.unitPriceMinor,
          'reason': p.after.manualPriceMetadata!.reason,
        },
      };
      if (!LocalPricingEventIdentity.jsonEqual(original, frozen.toJson())) {
        throw StateError('Identidad de operación reutilizada.');
      }
      return CambioPrecioLineaResult(
        applied: true,
        operationId: applied.eventId,
        version: applied.baseVersion! + 1,
        totalMinor: p.totalMinor,
        pricingContractVersion: 3,
      );
    }
    final sale = await store.findById(c.saleId);
    if (sale == null ||
        await store.wasCleared(c.saleId) ||
        !sale.active ||
        sale.status != SaleStatus.borrador ||
        sale.userId != context.userId ||
        sale.deviceId != context.deviceId ||
        sale.version != c.expectedVersion ||
        sale.lastEventId != c.expectedDraftEventId ||
        sale.totalMinor != c.expectedTotalMinor) {
      throw StateError(
        'stale_base: el borrador cambió o ya no está disponible.',
      );
    }
    final lines = (await store.items(sale.id)).where((l) => l.active).toList();
    final target = lines
        .where((l) => l.id == c.saleItemId && l.saleId == sale.id)
        .firstOrNull;
    if (target != null && target.snapshot.priceSnapshotVersion == null) {
      throw StateError(
        'Recaptura explícita: la partida legada no acredita alternativas.',
      );
    }
    if (target == null ||
        target.snapshot.priceSelection != c.expectedPriceSelection) {
      throw StateError('stale_base: cambió la partida o su selección.');
    }
    var sum = BigInt.zero;
    for (final line in lines) {
      if (line.persistedTotalMinor != null &&
          line.persistedTotalMinor != line.snapshot.totalMinor) {
        throw StateError('El importe persistido de la partida es incoherente.');
      }
      sum += BigInt.from(line.snapshot.totalMinor);
    }
    if (sum != BigInt.from(sale.totalMinor)) {
      throw StateError('El total del borrador es incoherente.');
    }
    if (![2, 3].contains(sale.pricingContractVersion)) {
      throw StateError(
        'Recaptura explícita: falta cabecera de precio acreditada.',
      );
    }
    final before = target.snapshot;
    if (!LocalPricingEventIdentity.jsonEqual(
      before.toCapturedJson(),
      before.withPricingMode(sale.pricingMode ?? 'normal').toCapturedJson(),
    )) {
      throw StateError(
        'Las condiciones de precio del borrador son incoherentes.',
      );
    }
    final after = PrecioLineaVentaBorradorCambiadoPayload.resolveAfter(
      before: before,
      action: c.action,
      unitPriceMinor: c.unitPriceMinor,
      metadata: c.action == 'set_manual'
          ? ManualPriceMetadata(
              operationId: c.operationId,
              userId: frozen.userId,
              deviceId: frozen.deviceId,
              changedAtMs: frozen.changedAtMs,
              reason: c.reason,
            )
          : null,
    );
    if (after == null) {
      return CambioPrecioLineaResult(
        applied: false,
        operationId: c.operationId,
        version: sale.version,
        totalMinor: sale.totalMinor,
        pricingContractVersion: sale.pricingContractVersion!,
      );
    }
    final total =
        sum - BigInt.from(before.totalMinor) + BigInt.from(after.totalMinor);
    if (total < BigInt.zero ||
        total > BigInt.from(SaleItemSnapshot.maxInteger)) {
      throw const FormatException('Total fuera de rango.');
    }
    final payload = PrecioLineaVentaBorradorCambiadoPayload(
      action: c.action,
      saleItemId: c.saleItemId,
      expectedDraftEventId: c.expectedDraftEventId,
      expectedPriceSelection: c.expectedPriceSelection,
      previousPricingContractVersion: sale.pricingContractVersion!,
      pricingMode: sale.pricingMode ?? 'normal',
      before: before,
      after: after,
      previousTotalMinor: sale.totalMinor,
      totalMinor: total.toInt(),
    );
    if (target.version < 1 || target.version >= SaleItemSnapshot.maxInteger) {
      throw const FormatException('Revisión de partida fuera de rango.');
    }
    await availability.requireCompatible();
    await events.appendAndApply(
      SyncEvent(
        eventId: c.operationId,
        aggregateType: PrecioLineaVentaBorradorCambiadoPayload.aggregateType,
        aggregateId: c.saleId,
        eventType: PrecioLineaVentaBorradorCambiadoPayload.eventType,
        deviceId: frozen.deviceId,
        userId: frozen.userId,
        baseVersion: c.expectedVersion,
        createdAtLocal: DateTime.fromMillisecondsSinceEpoch(
          frozen.changedAtMs,
          isUtc: true,
        ),
        deliveryStatus: 'not_required',
        payload: payload.toJson(),
      ),
      refs: [
        LocalEventRef.affects(refType: 'sale', refId: c.saleId),
        LocalEventRef.affects(refType: 'sale_item', refId: c.saleItemId),
      ],
    );
    return CambioPrecioLineaResult(
      applied: true,
      operationId: c.operationId,
      version: sale.version + 1,
      totalMinor: total.toInt(),
      pricingContractVersion: 3,
    );
  });
}
