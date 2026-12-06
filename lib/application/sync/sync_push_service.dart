import 'payloads/supplier_order_layout_saved_payload.dart';
import 'supplier_order_operation.dart';
import 'payloads/recurso_inventario_eliminado_payload.dart';
import 'sync_capability_store.dart';
import 'sale_adjustment_sync_contract.dart';
import 'synced_event_history.dart';
import 'payloads/proveedor_creado_payload.dart';
import 'payloads/proveedor_actualizado_payload.dart';
import 'sync_health_service.dart';
import 'payloads/caja_abierta_payload.dart';
import 'payloads/caja_compartida_actualizada_payload.dart';
import 'payloads/caja_cerrada_payload.dart';
import 'payloads/cliente_actualizado_payload.dart';
import 'payloads/abono_cliente_registrado_payload.dart';
import 'payloads/venta_confirmada_payload.dart';
import 'dart:convert';

import 'package:http/http.dart' as http;

import 'exceptions/sync_push_exception.dart';
import 'models/sync_event.dart';
import 'models/sync_push_report.dart';
import 'payloads/categoria_actualizada_payload.dart';
import 'payloads/categoria_eliminada_payload.dart';
import 'payloads/categoria_movida_payload.dart';
import 'payloads/producto_creado_payload.dart';
import 'payloads/producto_actualizado_payload.dart';
import 'payloads/movimiento_financiero_registrado_payload.dart';
import 'payloads/movimiento_inventario_registrado_payload.dart';
import 'payloads/recurso_inventario_actualizado_payload.dart';
import 'sync_conflict_projection_cleaner.dart';
import 'sync_endpoint_config.dart';
import 'sync_persistence.dart';

class SyncPushService {
  SyncPushService({
    required SyncPersistence syncPersistence,
    required SyncEndpointConfig endpointConfig,
    required SyncConflictProjectionCleaner conflictProjectionCleaner,
    http.Client? client,
    SyncCapabilityStore? capabilityStore,
  }) : _capabilityStore = capabilityStore,
       _syncPersistence = syncPersistence,
       _endpointConfig = endpointConfig,
       _conflictProjectionCleaner = conflictProjectionCleaner,
       _client = client ?? http.Client();

  /// Los eventos restantes siguen pendientes para la siguiente vuelta del monitor.
  static const maxEventsPerPush = 150;

  final SyncCapabilityStore? _capabilityStore;
  final SyncPersistence _syncPersistence;
  final SyncEndpointConfig _endpointConfig;
  final SyncConflictProjectionCleaner _conflictProjectionCleaner;
  final http.Client _client;

  Future<SyncPushReport> pushPendingEvents() async {
    final events = await _syncPersistence.pendingEvents();
    final pendingEventIds = events.map((event) => event.eventId).toSet();
    final orderRefs =
        events.any(
          (e) => SupplierOrderOperation.eventTypes.contains(e.eventType),
        )
        ? await _syncPersistence.refsForEvents(
            events.map((e) => e.eventId).toList(),
          )
        : <StoredEventRef>[];
    final causalConflicts = <SyncEvent>[];
    final eligibleEvents = <SyncEvent>[];
    final waitingEvents = <SyncEvent>[];
    for (var event in events) {
      if (SaleAdjustmentSyncContract.supports(event.eventType)) {
        final history = _syncPersistence;
        if (history is! SyncedEventHistory) {
          throw const SyncPushException(
            'Falta historia durable para resolver ajustes.',
          );
        }
        final base = await SaleAdjustmentSyncContract.resolve(
          event,
          history as SyncedEventHistory,
        );
        if (base['status'] == 'incident') {
          await _syncPersistence.updateEventSyncStatus(
            event.eventId,
            'conflict',
            rejectionReason:
                'Dependencia terminal: operación física conservada.',
          );
          causalConflicts.add(event);
          continue;
        }
        if (base['status'] == 'pending') {
          waitingEvents.add(event);
          continue;
        }
        event = event.copyWith(
          baseServerSequence: base['base_server_sequence'] as int,
        );
      }
      final target =
          (eligibleEvents.length >= maxEventsPerPush ||
              (eligibleEvents.isNotEmpty &&
                  (SupplierOrderOperation.eventTypes.contains(
                        event.eventType,
                      ) ||
                      eligibleEvents.any(
                        (e) => SupplierOrderOperation.eventTypes.contains(
                          e.eventType,
                        ),
                      ))) ||
              _dependsOnEventIds(event, pendingEventIds) ||
              (SupplierOrderOperation.eventTypes.contains(event.eventType) &&
                  orderRefs.any(
                    (ref) =>
                        ref.eventId == event.eventId &&
                        ref.relationship == 'uses' &&
                        events.any(
                          (dep) =>
                              dep.aggregateType == ref.refType &&
                              dep.aggregateId == ref.refId,
                        ),
                  )))
          ? waitingEvents
          : eligibleEvents;
      target.add(event);
    }
    if (causalConflicts.isNotEmpty) {
      await _propagateWaitingConflicts(waitingEvents, causalConflicts, {});
      final ids = causalConflicts.map((e) => e.eventId).toSet();
      waitingEvents.removeWhere((e) => ids.contains(e.eventId));
    }
    final report = await _pushEvents(
      eligibleEvents,
      waitingEvents: waitingEvents,
    );
    return SyncPushReport(
      total: report.total + causalConflicts.length,
      synced: report.synced,
      rejected: report.rejected,
      conflicts: report.conflicts + causalConflicts.length,
      pending: report.pending,
    );
  }

  Future<SyncPushReport> _pushEvents(
    List<SyncEvent> events, {
    List<SyncEvent> waitingEvents = const [],
  }) async {
    if (events.isEmpty) {
      return SyncPushReport(
        total: waitingEvents.length,
        synced: 0,
        rejected: 0,
        conflicts: 0,
        pending: waitingEvents.length,
      );
    }

    final needsOffer = events.any(
      (e) => switch (e.eventType) {
        ProductoCreadoPayload.eventType => ProductoCreadoPayload.fromJson(
          e.payload,
        ).knowsOfferPrice,
        ProductoActualizadoPayload.eventType =>
          ProductoActualizadoPayload.fromJson(e.payload).after.knowsOfferPrice,
        _ => false,
      },
    );
    if (needsOffer) {
      final health = await SyncHealthService(
        endpointConfig: _endpointConfig,
        capabilityStore: _capabilityStore,
        client: _client,
      ).check();
      if (!health.isAvailable ||
          !health.capabilities.contains('offer_pricing_v2')) {
        throw const SyncPushException(
          'Servidor incompatible con offer_pricing_v2. Los cambios siguen pendientes.',
        );
      }
    }
    final needsReplenishment = events.any((e) {
      final states = switch (e.eventType) {
        ProductoCreadoPayload.eventType => [
          ProductoCreadoPayload.fromJson(e.payload),
        ],
        ProductoActualizadoPayload.eventType => [
          ProductoActualizadoPayload.fromJson(e.payload).before,
          ProductoActualizadoPayload.fromJson(e.payload).after,
        ],
        _ => <ProductoCreadoPayload>[],
      };
      return states
          .expand((p) => p.variantes)
          .any(
            (v) =>
                v.replenishment.supplierId != null ||
                v.replenishment.targetAtomic != null,
          );
    });
    if (needsReplenishment) {
      final health = await SyncHealthService(
        endpointConfig: _endpointConfig,
        capabilityStore: _capabilityStore,
        client: _client,
      ).check();
      if (!health.isAvailable ||
          !health.capabilities.contains('supplier_replenishment_v1')) {
        throw const SyncPushException(
          'Actualiza el servidor para sincronizar reposición. Los cambios siguen pendientes.',
        );
      }
    }
    if (events.any(
      (e) => e.eventType == CajaCompartidaActualizadaPayload.eventType,
    )) {
      final health = await SyncHealthService(
        endpointConfig: _endpointConfig,
        client: _client,
        capabilityStore: _capabilityStore,
      ).check();
      if (!health.isAvailable ||
          !health.capabilities.contains('shared_cash_v1')) {
        throw const SyncPushException(
          'Actualiza el servidor para sincronizar cajas compartidas. Los eventos siguen pendientes.',
        );
      }
    }
    if (events.any(
      (e) => e.eventType == SupplierOrderLayoutSavedPayload.eventType,
    )) {
      final health = await SyncHealthService(
        endpointConfig: _endpointConfig,
        client: _client,
        capabilityStore: _capabilityStore,
      ).check();
      if (!health.isAvailable ||
          !health.capabilities.contains(
            SupplierOrderLayoutSavedPayload.capability,
          )) {
        throw const SyncPushException(
          'Actualiza el servidor para sincronizar el orden de pedidos. Se conservan los cambios pendientes.',
        );
      }
    }
    final needsSuppliers = events.any(
      (e) => switch (e.eventType) {
        ProveedorCreadoPayload.eventType ||
        ProveedorActualizadoPayload.eventType => true,
        ProductoCreadoPayload.eventType =>
          ProductoCreadoPayload.fromJson(
                e.payload,
              ).variantes.first.proveedores !=
              null,
        ProductoActualizadoPayload.eventType =>
          ProductoActualizadoPayload.fromJson(
                e.payload,
              ).after.variantes.first.proveedores !=
              null,
        _ => false,
      },
    );
    if (needsSuppliers) {
      final health = await SyncHealthService(
        endpointConfig: _endpointConfig,
        capabilityStore: _capabilityStore,
        client: _client,
      ).check();
      if (!health.isAvailable ||
          !health.capabilities.contains('product_suppliers_v1')) {
        throw const SyncPushException(
          'Actualiza el servidor y todos los clientes para sincronizar proveedores. Los cambios siguen pendientes.',
        );
      }
    }
    if (events.any((e) => SaleAdjustmentSyncContract.supports(e.eventType))) {
      final health = await SyncHealthService(
        endpointConfig: _endpointConfig,
        capabilityStore: _capabilityStore,
        client: _client,
      ).check();
      if (!health.isAvailable ||
          !health.capabilities.contains('sale_adjustments_v1') ||
          !health.capabilities.contains('sale_reconciliations_v1')) {
        throw const SyncPushException(
          'Servidor incompatible con anulaciones y devoluciones v1. Las operaciones siguen pendientes.',
        );
      }
    }
    if (events.any(
      (e) => SupplierOrderOperation.eventTypes.contains(e.eventType),
    )) {
      final health = await SyncHealthService(
        endpointConfig: _endpointConfig,
        capabilityStore: _capabilityStore,
        client: _client,
      ).check();
      if (!health.isAvailable ||
          !health.capabilities.contains('supplier_orders_v1') ||
          (events.any(
                (e) => {
                  'supplier_receipt_confirmed',
                  'supplier_order_closed',
                }.contains(e.eventType),
              ) &&
              !health.capabilities.contains('supplier_receipts_v1'))) {
        throw const SyncPushException(
          'Actualiza el servidor para sincronizar pedidos. Se conservan pendientes.',
        );
      }
    }
    final response = await _postEvents(events);
    final Map<String, Object?> decodedBody;
    final Map<String, _RemoteEventResult> remoteResults;
    try {
      decodedBody = _decodeResponseBody(response.body);
      remoteResults = _extractRemoteResults(decodedBody, events);
    } on SyncPushException {
      rethrow;
    } catch (error) {
      throw SyncPushException('Respuesta invalida del servidor: $error');
    }

    return _syncPersistence.runInTransaction(
      () => _applyPushResults(events, waitingEvents, remoteResults),
    );
  }

  Future<SyncPushReport> _applyPushResults(
    List<SyncEvent> events,
    List<SyncEvent> waitingEvents,
    Map<String, _RemoteEventResult> remoteResults,
  ) async {
    var synced = 0;
    var rejected = 0;
    var pending = 0;
    final conflictEvents = <SyncEvent>[];
    final rejectedEvents = <SyncEvent>[];
    final rejectedIds = <String>{};

    for (final event in events) {
      final result = remoteResults[event.eventId];
      final status = _effectiveDeliveryStatus(result);
      if (status == 'pending') {
        if (result?.status == 'pending') {
          await _syncPersistence.updateEventSyncStatus(
            event.eventId,
            'pending',
            rejectionReason: result?.reason,
          );
        }
        pending++;
        continue;
      }
      await _persistRemoteResult(event, result!, status);
      switch (status) {
        case 'delivered':
          synced++;
        case 'rejected':
          rejected++;
          rejectedIds.add(event.eventId);
          if (event.eventType == RecursoInventarioEliminadoPayload.eventType ||
              event.aggregateType == 'supplier_order' ||
              event.aggregateType ==
                  SupplierOrderLayoutSavedPayload.aggregateType ||
              event.aggregateType == ProveedorCreadoPayload.aggregateType ||
              event.aggregateType == ProductoCreadoPayload.aggregateType ||
              event.eventType ==
                  MovimientoInventarioRegistradoPayload.eventType) {
            rejectedEvents.add(event);
          }
        case 'conflict':
          conflictEvents.add(event);
      }
    }

    final waitingConflicts = await _propagateWaitingConflicts(
      waitingEvents,
      conflictEvents,
      rejectedIds,
    );
    final toRestore = [...conflictEvents, ...rejectedEvents]
      ..sort((a, b) => (b.localSequence ?? 0).compareTo(a.localSequence ?? 0));
    for (final event in toRestore) {
      await _conflictProjectionCleaner.hideConflictProjection(event);
    }

    return SyncPushReport(
      total: events.length + waitingEvents.length,
      synced: synced,
      rejected: rejected,
      conflicts: conflictEvents.length,
      pending: pending + waitingEvents.length - waitingConflicts,
    );
  }

  String _effectiveDeliveryStatus(_RemoteEventResult? result) {
    return switch (result?.status) {
      'accepted' => 'delivered',
      'duplicate' => result!.originalSyncStatus ?? 'delivered',
      'rejected' => 'rejected',
      'conflict' => 'conflict',
      _ => 'pending',
    };
  }

  Future<void> _persistRemoteResult(
    SyncEvent event,
    _RemoteEventResult result,
    String status,
  ) async {
    await _syncPersistence.updateEventSyncStatus(
      event.eventId,
      status,
      serverSequence: result.serverSequence,
      serverTime: result.serverTime,
      rejectionReason: result.reason,
    );
    final serverSequence = result.serverSequence;
    if (serverSequence != null) {
      await _syncPersistence.markRefsSynced(event.eventId, serverSequence);
    }
  }

  Future<int> _propagateWaitingConflicts(
    List<SyncEvent> waitingEvents,
    List<SyncEvent> conflictEvents,
    Set<String> rejectedIds,
  ) async {
    final conflictedEventIds = conflictEvents
        .map((event) => event.eventId)
        .toSet();
    conflictedEventIds.addAll(rejectedIds);
    var waitingConflicts = 0;
    for (final event in waitingEvents) {
      if (!_dependsOnEventIds(event, conflictedEventIds)) continue;

      await _syncPersistence.updateEventSyncStatus(
        event.eventId,
        'conflict',
        rejectionReason: 'El evento depende de otro evento local en conflicto.',
      );
      conflictEvents.add(event);
      conflictedEventIds.add(event.eventId);
      waitingConflicts++;
    }
    return waitingConflicts;
  }

  bool _dependsOnEventIds(SyncEvent event, Set<String> eventIds) {
    if (SupplierOrderOperation.eventTypes.contains(event.eventType)) {
      return eventIds.contains(
        SupplierOrderOperation.decode(event).baseEventId,
      );
    }
    if (SaleAdjustmentSyncContract.supports(event.eventType)) {
      return SaleAdjustmentSyncContract.dependencies(
        event,
      ).any(eventIds.contains);
    }
    switch (event.eventType) {
      case CajaCompartidaActualizadaPayload.eventType:
        return CajaCompartidaActualizadaPayload.fromJson(
          event.payload,
        ).dependencyEventIds.any(eventIds.contains);
      case CajaAbiertaPayload.eventType:
        return CajaAbiertaPayload.fromJson(
          event.payload,
        ).dependencyEventIds.any(eventIds.contains);
      case CajaCerradaPayload.eventType:
        return CajaCerradaPayload.fromJson(
          event.payload,
        ).dependencyEventIds.any(eventIds.contains);
      case SupplierOrderLayoutSavedPayload.eventType:
        final p = SupplierOrderLayoutSavedPayload.fromJson(event.payload);
        return [...p.dependencyEventIds, ?p.baseEventId].any(eventIds.contains);
      case ProveedorActualizadoPayload.eventType:
        return eventIds.contains(
          ProveedorActualizadoPayload.fromJson(event.payload).baseEventId,
        );
      case ClienteActualizadoPayload.eventType:
        return eventIds.contains(
          ClienteActualizadoPayload.fromJson(event.payload).baseEventId,
        );
      case AbonoClienteRegistradoPayload.eventType:
        return AbonoClienteRegistradoPayload.fromJson(
          event.payload,
        ).dependencyEventIds.any(eventIds.contains);
      case VentaConfirmadaPayload.eventType:
        return VentaConfirmadaPayload.fromJson(
          event.payload,
        ).dependencyEventIds.any(eventIds.contains);
      case CategoriaActualizadaPayload.eventType:
        final payload = CategoriaActualizadaPayload.fromJson(event.payload);
        return eventIds.contains(payload.baseEventId);
      case CategoriaMovidaPayload.eventType:
        final payload = CategoriaMovidaPayload.fromJson(event.payload);
        return eventIds.contains(payload.baseEventId) ||
            eventIds.contains(payload.categoriaDesplazadaBaseEventId);
      case CategoriaEliminadaPayload.eventType:
        final payload = CategoriaEliminadaPayload.fromJson(event.payload);
        return eventIds.contains(payload.baseEventId) ||
            payload.categoriasDesplazadas.any(
              (category) => eventIds.contains(category.baseEventId),
            );
      case ProductoActualizadoPayload.eventType:
        return ProductoActualizadoPayload.fromJson(
          event.payload,
        ).dependencyEventIds.any(eventIds.contains);
      case ProductoCreadoPayload.eventType:
        final payload = ProductoCreadoPayload.fromJson(event.payload);
        return payload.dependenciasProveedores.any(
              (d) => eventIds.contains(d.dependsOnEventId),
            ) ||
            switch (payload.dependenciaCategoria?.dependsOnEventId) {
              final dependencyEventId? => eventIds.contains(dependencyEventId),
              null => false,
            } ||
            payload.dependenciasInventario.any(
              (dependency) =>
                  dependency.dependsOnEventId != null &&
                  eventIds.contains(dependency.dependsOnEventId),
            );
      case RecursoInventarioEliminadoPayload.eventType:
        return eventIds.contains(
          RecursoInventarioEliminadoPayload.fromJson(event.payload).baseEventId,
        );
      case RecursoInventarioActualizadoPayload.eventType:
        final payload = RecursoInventarioActualizadoPayload.fromJson(
          event.payload,
        );
        return eventIds.contains(payload.baseEventId);
      case MovimientoInventarioRegistradoPayload.eventType:
        final payload = MovimientoInventarioRegistradoPayload.fromJson(
          event.payload,
        );
        return eventIds.contains(payload.baseEventId);
      case MovimientoFinancieroRegistradoPayload.eventType:
        return MovimientoFinancieroRegistradoPayload.fromJson(
          event.payload,
        ).dependencyEventIds.any(eventIds.contains);
      default:
        return false;
    }
  }

  Future<http.Response> _postEvents(List<SyncEvent> events) async {
    return _postPushBody(
      deviceId: events.first.deviceId,
      events: events.map((event) => event.toPushJson()).toList(),
    );
  }

  Future<http.Response> _postPushBody({
    required String deviceId,
    required List<Map<String, Object?>> events,
  }) async {
    final uri = Uri.parse('${_endpointConfig.baseUrl}/sync/push');
    final lastFullPullServerSequence = await _syncPersistence
        .lastFullPullServerSequence();
    final lastPreflightServerSequence = await _syncPersistence
        .lastPreflightServerSequence();
    final body = <String, Object?>{
      'device_id': deviceId,
      'last_full_pull_server_sequence': lastFullPullServerSequence,
      'last_preflight_server_sequence': lastPreflightServerSequence == 0
          ? null
          : lastPreflightServerSequence,
      'events': events,
    };

    try {
      final response = await _client.post(
        uri,
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode(body),
      );

      if (response.statusCode < 200 || response.statusCode >= 300) {
        throw SyncPushException(
          'Error enviando eventos: ${response.statusCode} ${response.body}',
        );
      }

      return response;
    } on SyncPushException {
      rethrow;
    } catch (error) {
      throw SyncPushException('Error enviando eventos: $error');
    }
  }

  Map<String, Object?> _decodeResponseBody(String body) {
    if (body.trim().isEmpty) return const <String, Object?>{};

    final decoded = jsonDecode(body);
    if (decoded is Map<String, Object?>) return decoded;
    if (decoded is Map) {
      return decoded.map((key, value) => MapEntry(key.toString(), value));
    }

    throw const SyncPushException('Respuesta invalida del servidor.');
  }

  Map<String, _RemoteEventResult> _extractRemoteResults(
    Map<String, Object?> responseBody,
    List<SyncEvent> events,
  ) {
    final results = <String, _RemoteEventResult>{};
    final resultLists = [
      responseBody['events'],
      responseBody['results'],
      responseBody['event_results'],
    ];

    for (final resultList in resultLists) {
      if (resultList is! List) continue;

      for (final item in resultList) {
        if (item is! Map) continue;
        final data = item.cast<String, Object?>();
        final eventId = data['event_id'] as String?;
        final status = _readStatus(data);
        if (eventId == null || status == null) continue;

        results[eventId] = _RemoteEventResult(
          status: status,
          serverSequence: _readInt(data['server_sequence']),
          serverTime: _readDateTime(
            data['created_at_server'] ?? data['server_time'],
          ),
          originalSyncStatus: _readOriginalSyncStatus(data),
          reason: data['reason'] as String?,
        );
      }
    }

    final topLevelStatus = _readStatus(responseBody);
    if (topLevelStatus != null && results.isEmpty) {
      for (final event in events) {
        results[event.eventId] = _RemoteEventResult(
          status: topLevelStatus,
          serverSequence: _readInt(responseBody['server_sequence']),
          serverTime: _readDateTime(
            responseBody['created_at_server'] ?? responseBody['server_time'],
          ),
          originalSyncStatus: _readOriginalSyncStatus(responseBody),
          reason: responseBody['reason'] as String?,
        );
      }
    }

    return results;
  }

  String? _readStatus(Map<String, Object?> data) {
    final value = data['status'] ?? data['result'] ?? data['state'];
    if (value is! String) return null;

    final normalized = value.toLowerCase();
    const knownStatuses = {
      'accepted',
      'duplicate',
      'rejected',
      'conflict',
      'pending',
    };
    return knownStatuses.contains(normalized) ? normalized : null;
  }

  String? _readOriginalSyncStatus(Map<String, Object?> data) {
    final value = data['original_sync_status'] ?? data['sync_status'];
    if (value is! String) return null;

    final normalized = value.toLowerCase();
    const knownStatuses = {
      'pending',
      'synced',
      'delivered',
      'rejected',
      'conflict',
    };
    if (!knownStatuses.contains(normalized)) return null;
    return normalized == 'synced' ? 'delivered' : normalized;
  }

  int? _readInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  DateTime? _readDateTime(Object? value) {
    if (value is! String) return null;
    return DateTime.tryParse(value);
  }
}

class _RemoteEventResult {
  const _RemoteEventResult({
    required this.status,
    required this.serverSequence,
    required this.serverTime,
    required this.originalSyncStatus,
    required this.reason,
  });

  final String status;
  final int? serverSequence;
  final DateTime? serverTime;
  final String? originalSyncStatus;
  final String? reason;
}
