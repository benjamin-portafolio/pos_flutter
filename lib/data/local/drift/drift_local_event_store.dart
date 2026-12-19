import '../../../application/sync/payloads/precio_linea_venta_borrador_cambiado_payload.dart';
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';

import '../../../application/config/app_config.dart';
import '../../../application/config/app_config_controller.dart';
import '../../../application/sync/event_processor.dart';
import '../../../application/sync/local_event_store.dart';
import '../../../application/sync/models/sync_event.dart';
import '../../../application/sync/payloads/producto_agregado_borrador_payload.dart';
import '../../../application/sync/payloads/producto_actualizado_borrador_payload.dart';
import '../../../application/sync/payloads/producto_eliminado_borrador_payload.dart';
import '../../../application/sync/payloads/venta_borrador_limpiada_payload.dart';
import '../../../application/sync/payloads/cotizacion_guardada_payload.dart';
import '../../../application/sync/payloads/cotizacion_recuperada_payload.dart';
import '../../../application/sync/payloads/tarifa_venta_borrador_cambiada_payload.dart';
import 'app_database.dart';
import '../../../application/sync/payloads/cliente_venta_borrador_seleccionado_payload.dart';

class DriftLocalEventStore
    implements
        LocalEventStore,
        LocalAtomicEventBatchStore,
        LocalTransactionalEventStore {
  DriftLocalEventStore({
    required AppDatabase db,
    required EventDao eventDao,
    required EventRefDao eventRefDao,
    required EventProcessor eventProcessor,
    AppConfigController? appConfigController,
    Uuid uuid = const Uuid(),
  }) : _db = db,
       _eventDao = eventDao,
       _eventRefDao = eventRefDao,
       _eventProcessor = eventProcessor,
       _appConfigController = appConfigController,
       _uuid = uuid;

  @override
  bool get isStandalone => _appConfigController?.mode == AppMode.standalone;

  @override
  Future<T> runInTransaction<T>(Future<T> Function() action) =>
      _db.transaction(action);

  static const _localPendingSource = 'local_pending';

  final AppDatabase _db;
  final EventDao _eventDao;
  final EventRefDao _eventRefDao;
  final EventProcessor _eventProcessor;
  final AppConfigController? _appConfigController;
  final Uuid _uuid;

  @override
  Future<void> appendAndApply(
    SyncEvent event, {
    required List<LocalEventRef> refs,
  }) async {
    await appendAndApplyBatchAtomically([
      LocalEventAppend(event: event, refs: refs),
    ]);
  }

  @override
  Future<void> appendAndApplyBatchAtomically(
    List<LocalEventAppend> entries,
  ) async {
    if (entries.isEmpty) {
      throw ArgumentError.value(
        entries,
        'entries',
        'El lote no puede estar vacío.',
      );
    }
    for (final entry in entries) {
      if (entry.event.eventType ==
          PrecioLineaVentaBorradorCambiadoPayload.eventType) {
        final p = PrecioLineaVentaBorradorCambiadoPayload.fromJson(
          entry.event.payload,
        );
        p.validateEvent(entry.event);
        if (entry.refs.length != 2 ||
            !entry.refs.any(
              (r) =>
                  r.refType == 'sale' &&
                  r.refId == entry.event.aggregateId &&
                  r.relationship == 'affects',
            ) ||
            !entry.refs.any(
              (r) =>
                  r.refType == 'sale_item' &&
                  r.refId == p.saleItemId &&
                  r.relationship == 'affects',
            )) {
          throw ArgumentError(
            'La edición de precio requiere las refs exactas de venta y partida.',
          );
        }
      }
      if (entry.refs.isEmpty) {
        throw ArgumentError.value(
          entry.refs,
          'refs',
          'Debe incluir al menos una referencia al agregado principal.',
        );
      }
    }
    await _db.transaction(() async {
      for (final entry in entries) {
        final localEvent = _localEventForCurrentMode(entry.event);
        await _eventDao.insertarEvento(
          _eventCompanionFrom(localEvent).copyWith(
            applicationStatus:
                const {
                  TarifaVentaBorradorCambiadaPayload.eventType,
                  PrecioLineaVentaBorradorCambiadoPayload.eventType,
                }.contains(localEvent.eventType)
                ? const Value('failed')
                : Value(localEvent.applicationStatus),
          ),
        );
        if (_appConfigController?.mode != AppMode.standalone) {
          await _eventRefDao.insertarReferencias(
            entry.refs
                .map((ref) => _eventRefCompanionFrom(localEvent, ref))
                .toList(),
          );
        }
        await _eventProcessor.apply(localEvent);
        if (const {
          TarifaVentaBorradorCambiadaPayload.eventType,
          PrecioLineaVentaBorradorCambiadoPayload.eventType,
        }.contains(localEvent.eventType)) {
          await (_db.update(
            _db.events,
          )..where((t) => t.eventId.equals(localEvent.eventId))).write(
            const EventsCompanion(applicationStatus: Value('applied')),
          );
        }
      }
    });
  }

  SyncEvent _localEventForCurrentMode(SyncEvent event) {
    final mode = _appConfigController?.mode;
    // Esta familia registra cambios de borrador que permanecen locales para
    // siempre. Confirmar una venta requerirá otro evento, no promover éstos.
    final localDraft =
        event.aggregateType == ProductoAgregadoBorradorPayload.aggregateType &&
        const {
          ClienteVentaBorradorSeleccionadoPayload.eventType,
          ProductoAgregadoBorradorPayload.eventType,
          ProductoActualizadoBorradorPayload.eventType,
          ProductoEliminadoBorradorPayload.eventType,
          VentaBorradorLimpiadaPayload.eventType,
          TarifaVentaBorradorCambiadaPayload.eventType,
          PrecioLineaVentaBorradorCambiadoPayload.eventType,
        }.contains(event.eventType);
    final localQuotation =
        event.aggregateType == CotizacionGuardadaPayload.aggregateType &&
        const {
          CotizacionGuardadaPayload.eventType,
          CotizacionRecuperadaPayload.eventType,
        }.contains(event.eventType);
    if (mode == AppMode.standalone || localDraft || localQuotation) {
      return event.copyWith(
        applicationStatus: 'applied',
        deliveryStatus: 'not_required',
      );
    }

    return event.copyWith(
      applicationStatus: 'applied',
      deliveryStatus: event.deliveryStatus == 'not_required'
          ? 'pending'
          : event.deliveryStatus,
    );
  }

  EventsCompanion _eventCompanionFrom(SyncEvent event) {
    return EventsCompanion.insert(
      eventId: event.eventId,
      aggregateType: event.aggregateType,
      aggregateId: event.aggregateId,
      eventType: event.eventType,
      deviceId: event.deviceId,
      userId: event.userId,
      serverSequence: Value(event.serverSequence),
      baseServerSequence: Value(event.baseServerSequence),
      baseVersion: Value(event.baseVersion),
      createdAtLocal: event.createdAtLocal,
      createdAtServer: Value(event.createdAtServer),
      payload: event.payloadJson,
      applicationStatus: Value(event.applicationStatus),
      deliveryStatus: Value(event.deliveryStatus),
      rejectionReason: Value(event.rejectionReason),
    );
  }

  EventRefsCompanion _eventRefCompanionFrom(
    SyncEvent event,
    LocalEventRef ref,
  ) {
    return EventRefsCompanion.insert(
      eventRefId: _uuid.v4(),
      eventId: event.eventId,
      refType: ref.refType,
      refId: ref.refId,
      relationship: ref.relationship,
      source: _localPendingSource,
    );
  }
}
