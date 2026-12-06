import 'package:uuid/uuid.dart';

import '../../../domain/inventario/inventory_quantity_codec.dart';
import '../../../domain/inventario/nombre_recurso_inventario.dart';
import '../../../domain/inventario/tipo_movimiento_inventario.dart';
import '../../sync/local_event_store.dart';
import '../../sync/synced_event_history.dart';
import '../../sync/models/sync_event.dart';
import '../../sync/payloads/inventory_movement_payload.dart';
import '../../sync/payloads/movimiento_inventario_registrado_payload.dart';
import '../../sync/payloads/recurso_inventario_actualizado_payload.dart';
import '../../sync/payloads/recurso_inventario_creado_payload.dart';
import '../../sync/projections/inventory_projection_store.dart';
import 'crear_recurso_inventario_command.dart';
import 'eliminar_recurso_inventario_command.dart';
import '../../sync/payloads/recurso_inventario_eliminado_payload.dart';
import '../../sync/inventory_deletion_policy.dart';
import '../../sync/projections/variant_inventory_tracking_store.dart';
import 'editar_recurso_inventario_command.dart';
import 'registrar_movimiento_inventario_command.dart';
import 'registrar_entrada_confirmada_command.dart';
import 'registrar_entrada_confirmada_result.dart';
import 'establecer_existencias_inventario_command.dart';
import '../local_command_context.dart';

class InventoryCommandService {
  InventoryCommandService({
    required LocalEventStore eventStore,
    required LocalCommandContext commandContext,
    required InventoryProjectionStore inventoryProjectionStore,
    SyncedEventHistory? history,
    VariantInventoryTrackingStore? trackingStore,
    Uuid uuid = const Uuid(),
  }) : _eventStore = eventStore,
       _commandContext = commandContext,
       _inventoryProjectionStore = inventoryProjectionStore,
       _history = history,
       _trackingStore = trackingStore,
       _uuid = uuid;

  final LocalEventStore _eventStore;
  final LocalCommandContext _commandContext;
  final InventoryProjectionStore _inventoryProjectionStore;
  final Uuid _uuid;
  final SyncedEventHistory? _history;
  final VariantInventoryTrackingStore? _trackingStore;

  /// Prepara el ajuste dentro de la transacción de importación que lo aplicará.
  /// Nunca sustituye silenciosamente la base revisada por el saldo vigente.
  Future<LocalEventAppend?> prepararAjusteExistencias(
    EstablecerExistenciasInventarioCommand command,
  ) async {
    final base = command.base;
    final item = await _inventoryProjectionStore.findItemById(
      base.inventoryItemId,
    );
    final balance = await _inventoryProjectionStore.findBalanceByItemId(
      base.inventoryItemId,
    );
    if (item == null ||
        !item.active ||
        item.defaultUnitId != base.unitId ||
        balance == null ||
        balance.lastEventId != base.balanceEventId ||
        balance.quantityOnHandAtomic != base.cantidadAtomic) {
      throw const InventoryProjectionConflict(
        'Las existencias o su unidad cambiaron. Vuelve a revisar el archivo.',
      );
    }
    final unit = await _inventoryProjectionStore.findUnitById(base.unitId);
    if (unit == null || !unit.active || command.cantidadAtomic < 0) {
      throw const FormatException(
        'Existencias o unidad de inventario inválidas.',
      );
    }
    final delta = command.cantidadAtomic - balance.quantityOnHandAtomic;
    if (delta == 0) return null;
    return _movementAppend(
      item: item,
      movementType: TipoMovimientoInventario.manualAdjustment,
      quantityDeltaAtomic: delta,
      reason: 'Actualización de existencias por CSV',
      baseEventId:
          item.lastEventId ??
          item.createdEventId ??
          (throw StateError('El recurso no tiene un evento base trazable.')),
      baseVersion: item.version,
      baseServerSequence: item.lastServerSequence,
    );
  }

  Future<void> eliminarRecurso(EliminarRecursoInventarioCommand command) async {
    final store = _eventStore;
    final tracking = _trackingStore;
    if (store is! LocalTransactionalEventStore || tracking == null) {
      throw StateError(
        'La eliminación requiere transacción y validación de dependencias.',
      );
    }
    await (store as LocalTransactionalEventStore).runInTransaction(() async {
      final item = await _inventoryProjectionStore.findItemById(
        command.inventoryItemId.trim(),
      );
      if (item == null || !item.active) {
        throw const InventoryProjectionConflict(
          'El recurso no existe o está inactivo.',
        );
      }
      final reason = await InventoryDeletionPolicy(
        _inventoryProjectionStore,
        tracking,
      ).blockingReason(item.id);
      if (reason != null) throw InventoryProjectionConflict(reason);
      final base = item.lastEventId ?? item.createdEventId;
      if (base == null) {
        throw StateError('El recurso no tiene una base trazable.');
      }
      final payload = RecursoInventarioEliminadoPayload.create(
        baseEventId: base,
      );
      await _eventStore.appendAndApply(
        SyncEvent(
          eventId: _uuid.v4(),
          aggregateType: RecursoInventarioEliminadoPayload.aggregateType,
          aggregateId: item.id,
          eventType: RecursoInventarioEliminadoPayload.eventType,
          deviceId: _commandContext.deviceId,
          userId: _commandContext.userId,
          baseVersion: item.version,
          baseServerSequence: item.lastServerSequence,
          createdAtLocal: DateTime.now(),
          payload: payload.toJson(),
        ),
        refs: [
          LocalEventRef.affects(refType: 'inventory_item', refId: item.id),
        ],
      );
    });
  }

  Future<void> crearRecurso(CrearRecursoInventarioCommand command) async {
    final name = NombreRecursoInventario.fromInput(command.nombre).value;
    final unitId = command.defaultUnitId.trim();
    final unit = await _inventoryProjectionStore.findUnitById(unitId);
    if (unit == null || !unit.active) {
      throw ArgumentError.value(
        command.defaultUnitId,
        'defaultUnitId',
        'La unidad seleccionada no existe o está inactiva.',
      );
    }

    final delta = command.quantityDeltaAtomic;
    if (delta != null && delta <= 0) {
      throw ArgumentError.value(
        delta,
        'quantityDeltaAtomic',
        'La existencia inicial debe ser positiva.',
      );
    }
    final reason = InventoryMovementPayload.normalizeReason(
      command.movementReason,
    );
    final inventoryItemId = _uuid.v4();
    final eventId = _uuid.v4();
    final movement = delta == null
        ? null
        : InventoryMovementPayload.create(
            movementId: _uuid.v4(),
            movementType: TipoMovimientoInventario.initialBalance,
            quantityDeltaAtomic: delta,
            reason: reason,
          );
    final payload = RecursoInventarioCreadoPayload.create(
      inventoryItemId: inventoryItemId,
      name: name,
      defaultUnitId: unitId,
      initialMovement: movement,
    );
    final event = SyncEvent(
      eventId: eventId,
      aggregateType: RecursoInventarioCreadoPayload.aggregateType,
      aggregateId: inventoryItemId,
      eventType: RecursoInventarioCreadoPayload.eventType,
      deviceId: _commandContext.deviceId,
      userId: _commandContext.userId,
      baseVersion: 1,
      createdAtLocal: DateTime.now(),
      payload: payload.toJson(),
    );

    await _eventStore.appendAndApply(
      event,
      refs: [
        LocalEventRef.affects(
          refType: 'inventory_item',
          refId: inventoryItemId,
        ),
        LocalEventRef.uses(refType: 'unit', refId: unitId),
        if (movement != null)
          LocalEventRef.affects(
            refType: 'inventory_movement',
            refId: movement.movementId,
          ),
      ],
    );
  }

  /// Registra un movimiento suelto sobre un recurso existente.
  ///
  /// No acepta nombre: el movimiento se aplica y se persiste por sí solo, sin
  /// tocar la identidad del recurso ni encadenar un evento de edición.
  Future<void> registrarMovimiento(
    RegistrarMovimientoInventarioCommand command,
  ) async {
    final item = await _inventoryProjectionStore.findItemById(
      command.inventoryItemId.trim(),
    );
    if (item == null || !item.active) {
      throw StateError('El recurso de inventario no existe o está inactivo.');
    }
    final baseEventId = item.lastEventId ?? item.createdEventId;
    if (baseEventId == null) {
      throw StateError('El recurso no tiene un evento base trazable.');
    }
    final entry = _movementAppend(
      item: item,
      movementType: command.movementType,
      quantityDeltaAtomic: command.quantityDeltaAtomic,
      reason: InventoryMovementPayload.normalizeReason(command.movementReason),
      baseEventId: baseEventId,
      baseVersion: item.version,
      baseServerSequence: item.lastServerSequence,
    );
    await _eventStore.appendAndApply(entry.event, refs: entry.refs);
  }

  /// Variante estricta para recepción. Los consumidores de registrarMovimiento
  /// conservan su semántica. Requiere transacción real e historial local.
  Future<RegistrarEntradaConfirmadaResult> registrarEntradaConfirmada(
    RegistrarEntradaConfirmadaCommand command,
  ) {
    final store = _eventStore;
    final history = _history;
    if (store is! LocalTransactionalEventStore || history == null) {
      throw StateError(
        'La entrada confirmada requiere transacción e historial.',
      );
    }
    return (store as LocalTransactionalEventStore).runInTransaction(() async {
      final base = command.base;
      final item = await _inventoryProjectionStore.findItemById(
        base.recurso.id,
      );
      final balance = await _inventoryProjectionStore.findBalanceByItemId(
        base.recurso.id,
      );
      final unit = await _inventoryProjectionStore.findUnitById(base.unidad.id);
      if (item == null ||
          !item.active ||
          item.version != base.recurso.version ||
          base.recurso.eventId == null ||
          (item.lastEventId ?? item.createdEventId) != base.recurso.eventId ||
          item.defaultUnitId != base.unidad.id ||
          unit == null ||
          !unit.active ||
          !base.unidad.activa ||
          unit.dimension != base.unidad.dimension.code ||
          unit.atomicFactor != base.unidad.factorAtomico ||
          unit.maxFractionDigits != base.unidad.maximosDecimales ||
          balance == null ||
          balance.version != base.saldoVersion ||
          balance.lastEventId != base.saldoEventId ||
          balance.quantityOnHandAtomic != base.existenciaAtomic ||
          balance.quantityAvailableAtomic != base.disponibleAtomic) {
        throw StateError(
          'El recurso, unidad o saldo cambió. Revisa la entrada.',
        );
      }
      final baseEvent = await history.eventById(base.recurso.eventId!);
      if (!(store as LocalTransactionalEventStore).isStandalone &&
          baseEvent?.deliveryStatus == 'not_required') {
        throw StateError(
          'El historial local requiere una importación explícita.',
        );
      }
      final quantity = command.cantidadAtomic;
      if (quantity <= 0 || quantity > 9007199254740991) {
        throw const FormatException('La entrada debe ser positiva y segura.');
      }
      const codec = InventoryQuantityCodec();
      codec.parsePositiveAtomic(
        codec.formatAtomic(quantity, base.unidad),
        base.unidad,
      );
      for (final saldo in [base.existenciaAtomic, base.disponibleAtomic]) {
        if ((BigInt.from(saldo) + BigInt.from(quantity)).abs() >
            BigInt.from(9007199254740991)) {
          throw const FormatException(
            'El saldo previsto excede el límite permitido.',
          );
        }
      }
      final entry = _movementAppend(
        item: item,
        movementType: TipoMovimientoInventario.stockReceipt,
        quantityDeltaAtomic: quantity,
        reason: null,
        baseEventId: base.recurso.eventId!,
        baseVersion: base.recurso.version,
        // Una base local pendiente aún no tiene secuencia oficial propia.
        // La secuencia heredada del recurso pertenece a su antecesor.
        baseServerSequence: baseEvent?.deliveryStatus == 'pending'
            ? null
            : item.lastServerSequence,
      );
      final payload = MovimientoInventarioRegistradoPayload.fromJson(
        entry.event.payload,
      );
      await _eventStore.appendAndApply(entry.event, refs: entry.refs);
      return RegistrarEntradaConfirmadaResult(
        inventoryItemId: item.id,
        eventId: entry.event.eventId,
        movementId: payload.movement.movementId,
      );
    });
  }

  Future<bool> editarRecurso(EditarRecursoInventarioCommand command) async {
    final item = await _inventoryProjectionStore.findItemById(
      command.inventoryItemId.trim(),
    );
    if (item == null || !item.active) {
      throw StateError('El recurso de inventario no existe o está inactivo.');
    }
    final baseEventId = item.lastEventId ?? item.createdEventId;
    if (baseEventId == null) {
      throw StateError('El recurso no tiene un evento base trazable.');
    }

    final name = NombreRecursoInventario.fromInput(command.nombre).value;
    final reason = _validateMovementFields(command);
    final entries = <LocalEventAppend>[];
    var nextBaseEventId = baseEventId;
    var nextBaseVersion = item.version;
    var nextBaseServerSequence = item.lastServerSequence;

    if (name != item.name) {
      final renamed = _buildRenameEvent(item, baseEventId, name);
      entries.add(renamed);
      nextBaseEventId = renamed.event.eventId;
      nextBaseVersion += 1;
      nextBaseServerSequence = null;
    }

    if (command.quantityDeltaAtomic != null) {
      entries.add(
        _movementAppend(
          item: item,
          movementType: command.movementType!,
          quantityDeltaAtomic: command.quantityDeltaAtomic!,
          reason: reason,
          baseEventId: nextBaseEventId,
          baseVersion: nextBaseVersion,
          baseServerSequence: nextBaseServerSequence,
        ),
      );
    }

    if (entries.isEmpty) return false;
    await _eventStore.appendAndApplyAll(entries);
    return true;
  }

  String? _validateMovementFields(EditarRecursoInventarioCommand command) {
    final hasMovement = command.quantityDeltaAtomic != null;
    if (hasMovement != (command.movementType != null)) {
      throw ArgumentError(
        'movementType y quantityDeltaAtomic deben declararse juntos.',
      );
    }
    final reason = InventoryMovementPayload.normalizeReason(
      command.movementReason,
    );
    if (!hasMovement && reason != null) {
      throw ArgumentError.value(
        command.movementReason,
        'movementReason',
        'No puede existir motivo sin movimiento.',
      );
    }

    return reason;
  }

  LocalEventAppend _buildRenameEvent(
    InventoryItemProjection item,
    String baseEventId,
    String name,
  ) {
    final eventId = _uuid.v4();
    final payload = RecursoInventarioActualizadoPayload.create(
      baseEventId: baseEventId,
      previousName: item.name,
      nextName: name,
    );
    return LocalEventAppend(
      event: SyncEvent(
        eventId: eventId,
        aggregateType: RecursoInventarioActualizadoPayload.aggregateType,
        aggregateId: item.id,
        eventType: RecursoInventarioActualizadoPayload.eventType,
        deviceId: _commandContext.deviceId,
        userId: _commandContext.userId,
        baseServerSequence: item.lastServerSequence,
        baseVersion: item.version,
        createdAtLocal: DateTime.now(),
        payload: payload.toJson(),
      ),
      refs: [LocalEventRef.affects(refType: 'inventory_item', refId: item.id)],
    );
  }

  LocalEventAppend _movementAppend({
    required InventoryItemProjection item,
    required TipoMovimientoInventario movementType,
    required int quantityDeltaAtomic,
    required String? reason,
    required String baseEventId,
    required int baseVersion,
    required int? baseServerSequence,
  }) {
    final movement = InventoryMovementPayload.create(
      movementId: _uuid.v4(),
      movementType: movementType,
      quantityDeltaAtomic: quantityDeltaAtomic,
      reason: reason,
    );
    if (movement.movementType == TipoMovimientoInventario.initialBalance ||
        movement.movementType == TipoMovimientoInventario.reversal) {
      throw ArgumentError.value(
        movement.movementType,
        'movementType',
        'El movimiento solo admite reposiciones o correcciones manuales.',
      );
    }
    final payload = MovimientoInventarioRegistradoPayload.create(
      baseEventId: baseEventId,
      movement: movement,
    );
    return LocalEventAppend(
      event: SyncEvent(
        eventId: _uuid.v4(),
        aggregateType: MovimientoInventarioRegistradoPayload.aggregateType,
        aggregateId: item.id,
        eventType: MovimientoInventarioRegistradoPayload.eventType,
        deviceId: _commandContext.deviceId,
        userId: _commandContext.userId,
        baseServerSequence: baseServerSequence,
        baseVersion: baseVersion,
        createdAtLocal: DateTime.now(),
        payload: payload.toJson(),
      ),
      refs: [
        LocalEventRef.affects(refType: 'inventory_item', refId: item.id),
        LocalEventRef.affects(
          refType: 'inventory_movement',
          refId: movement.movementId,
        ),
      ],
    );
  }
}
