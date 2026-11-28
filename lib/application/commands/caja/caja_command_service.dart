import 'shared_cash_online_gateway.dart';
import '../../sync/payloads/caja_compartida_actualizada_payload.dart';
import '../../sync/projections/cash_session_projection.dart';
import 'package:uuid/uuid.dart';
import '../../config/app_config_controller.dart';
import '../../sync/local_event_store.dart';
import '../../sync/models/sync_event.dart';
import '../../sync/payloads/caja_abierta_payload.dart';
import '../../sync/payloads/caja_cerrada_payload.dart';
import '../../sync/payloads/cash_binding_payload.dart';
import '../../sync/payloads/categoria_financiera_creada_payload.dart';
import '../../sync/projections/cash_projection_store.dart';
import '../local_command_context.dart';
import 'abrir_caja_command.dart';
import 'cerrar_caja_command.dart';

class CajaCommandService {
  CajaCommandService({
    required this.store,
    required this.events,
    required this.context,
    required this.config,
    this.sharedOnline,
  });
  final CashProjectionStore store;
  final LocalEventStore events;
  final LocalCommandContext context;
  final AppConfigController config;
  final SharedCashOnlineGateway? sharedOnline;
  bool get supportsShared => config.config.isServerSync && sharedOnline != null;
  void _checkEnabled() {
    if (!enabled) {
      throw StateError('La captura de caja aún no está habilitada.');
    }
  }

  /// Cambiar el ajuste no reinicia la app: se consulta en cada uso.
  bool get enabled => config.config.cashEnabled;

  Future<CashBindingPayload?> binding({
    required String method,
    required int amountMinor,
    bool affectsDrawer = true,
  }) async {
    if (!affectsDrawer || !enabled || method != 'cash' || amountMinor == 0) {
      return null;
    }
    final session = await store.current(context.deviceId);
    if (session?.shared != null &&
        (!config.config.isServerSync ||
            !session!.shared!.canRecord(context.deviceId))) {
      throw StateError(
        'Esta caja compartida está en cierre o ya terminaste tus operaciones.',
      );
    }
    if (session == null) {
      throw StateError(
        'Abre la caja de esta terminal antes de registrar efectivo.',
      );
    }
    return CashBindingPayload(
      sessionId: session.id,
      openingEventId: session.createdEventId!,
      movementId: const Uuid().v4(),
    );
  }

  Future<String> abrir(AbrirCajaCommand c) => store.atomic(() async {
    _checkEnabled();
    cashNonnegative(c.openingMinor);
    final previous = await store.find(c.sessionId);
    if (previous != null) {
      if (previous.deviceId != context.deviceId ||
          previous.openingMinor != c.openingMinor) {
        throw StateError('Esta apertura ya existe con otros datos.');
      }
      return previous.createdEventId!;
    }
    final latest = await store.latest(context.deviceId);
    if (await store.current(context.deviceId) != null) {
      throw StateError('Ya existe una caja abierta en esta terminal.');
    }
    final p = CajaAbiertaPayload(
      openingMinor: c.openingMinor,
      openedAtMs: DateTime.now().millisecondsSinceEpoch,
      previousCloseEventId: latest?.shared?.finalEventId ?? latest?.lastEventId,
      releaseEventIds: latest?.shared == null
          ? const []
          : [latest!.shared!.finishes[context.deviceId]!['event_id'] as String],
    );
    return _append(c.sessionId, CajaAbiertaPayload.eventType, p.toJson(), [
      LocalEventRef.affects(
        refType: CajaAbiertaPayload.aggregateType,
        refId: c.sessionId,
      ),
      LocalEventRef.requiresUnique(
        refType: 'cash_device',
        refId: context.deviceId,
      ),
      if (latest != null)
        LocalEventRef.uses(
          refType: CajaAbiertaPayload.aggregateType,
          refId: latest.id,
        ),
    ]);
  });
  Future<String> cerrar(CerrarCajaCommand c) => store.atomic(() async {
    _checkEnabled();
    cashNonnegative(c.countedMinor);
    final s = await store.find(c.sessionId);
    if (s?.shared != null) {
      throw StateError('Usa el corte provisional para una caja compartida.');
    }
    if (s == null || s.deviceId != context.deviceId) {
      throw StateError('La caja pertenece a otra terminal o no existe.');
    }
    final notes = financialOptionalText(c.notes, 'notes', 500);
    if (s.status == 'closed') {
      if (s.close!.countedMinor != c.countedMinor || s.close!.notes != notes) {
        throw StateError('El corte ya es inmutable.');
      }
      return s.lastEventId!;
    }
    final movements = await store.movements(s.id);
    final incoming = movements
        .where((m) => m.direction == 'in')
        .fold(BigInt.zero, (s, m) => s + BigInt.from(m.amountMinor));
    final outgoing = movements
        .where((m) => m.direction == 'out')
        .fold(BigInt.zero, (s, m) => s + BigInt.from(m.amountMinor));
    final expected = BigInt.from(s.openingMinor) + incoming - outgoing;
    final p = CajaCerradaPayload(
      openingEventId: s.createdEventId!,
      closedAtMs: DateTime.now().millisecondsSinceEpoch,
      countedMinor: c.countedMinor,
      incomeMinor: incoming.toString(),
      expenseMinor: outgoing.toString(),
      expectedMinor: expected.toString(),
      differenceMinor: (BigInt.from(c.countedMinor) - expected).toString(),
      notes: notes,
      movements: movements,
    );
    return _append(s.id, CajaCerradaPayload.eventType, p.toJson(), [
      LocalEventRef.affects(
        refType: CajaCerradaPayload.aggregateType,
        refId: s.id,
      ),
      LocalEventRef.uses(
        refType: CajaCerradaPayload.aggregateType,
        refId: s.id,
      ),
      for (final m in movements)
        LocalEventRef.uses(refType: 'cash_movement', refId: m.movementId),
    ]);
  });
  SharedCashOnlineGateway _online() {
    _checkEnabled();
    if (!supportsShared) {
      throw StateError('La caja compartida requiere modo servidor.');
    }
    return sharedOnline!;
  }

  Future<void> actualizarCompartidas() => _online().refresh();
  Future<void> abrirCompartida({
    required String sessionId,
    required String name,
    required int openingMinor,
  }) async {
    final online = _online();
    await online.refresh();
    final existing = await store.find(sessionId);
    if (existing != null) {
      if (existing.shared?.name != name.trim() ||
          existing.openingMinor != openingMinor ||
          existing.deviceId != context.deviceId) {
        throw StateError('La apertura ya existe con otros datos.');
      }
      return;
    }
    if (name.trim().isEmpty) {
      throw StateError('Escribe el nombre del cajón compartido.');
    }
    if (await store.current(context.deviceId) != null) {
      throw StateError('Esta terminal ya tiene una caja activa.');
    }
    final previous = await store.latest(context.deviceId);
    final p = CajaAbiertaPayload(
      openingMinor: openingMinor,
      openedAtMs: DateTime.now().millisecondsSinceEpoch,
      previousCloseEventId:
          previous?.shared?.finalEventId ?? previous?.lastEventId,
      releaseEventIds: previous?.shared == null
          ? const []
          : [
              previous!.shared!.finishes[context.deviceId]!['event_id']
                  as String,
            ],
      sharedName: name,
    );
    await online
        .submit(_event(sessionId, CajaAbiertaPayload.eventType, p.toJson()), [
          ..._refs(sessionId),
          LocalEventRef.requiresUnique(
            refType: 'cash_device',
            refId: context.deviceId,
          ),
        ]);
  }

  Future<void> suscribir(String sessionId) async {
    final online = _online();
    await online.refresh();
    final s = await store.find(sessionId);
    if (s?.shared == null) throw StateError('Caja compartida no disponible.');
    if (s!.shared!.members.containsKey(context.deviceId)) return;
    if (await store.current(context.deviceId) != null) {
      throw StateError('Esta terminal ya tiene otra caja activa.');
    }
    final p = CajaCompartidaActualizadaPayload(
      openingEventId: s.createdEventId!,
      action: 'subscribe',
    );
    await online.submit(
      _event(s.id, CajaCompartidaActualizadaPayload.eventType, p.toJson()),
      [
        ..._refs(s.id),
        LocalEventRef.requiresUnique(
          refType: 'cash_device',
          refId: context.deviceId,
        ),
      ],
    );
  }

  Future<CashSessionProjection> _shared(String id) async {
    _checkEnabled();
    if (!config.config.isServerSync) {
      throw StateError('La caja compartida requiere modo servidor.');
    }
    final s = await store.find(id);
    if (s?.shared == null ||
        !s!.shared!.members.containsKey(context.deviceId)) {
      throw StateError('Esta terminal no participa en esa caja.');
    }
    return s;
  }

  Future<String> terminarOperaciones(String sessionId) =>
      store.atomic(() async {
        final s = await _shared(sessionId);
        final prior = s.shared!.finishes[context.deviceId];
        if (prior != null) return prior['event_id'] as String;
        final p = CajaCompartidaActualizadaPayload(
          openingEventId: s.createdEventId!,
          action: 'finish',
          eventIds: await store.movementEventIds(s.id, context.deviceId),
        );
        return _append(
          s.id,
          CajaCompartidaActualizadaPayload.eventType,
          p.toJson(),
          _refs(s.id),
        );
      });
  Future<String> proponerCorte(CerrarCajaCommand c) => store.atomic(() async {
    var s = await _shared(c.sessionId);
    if (s.shared!.isFinal) throw StateError('Esta caja ya fue finalizada.');
    await terminarOperaciones(s.id);
    s = (await store.find(s.id))!;
    final p = CajaCompartidaActualizadaPayload(
      openingEventId: s.createdEventId!,
      action: 'propose',
      eventIds: [s.shared!.finishes[context.deviceId]!['event_id'] as String],
      close: await _snapshot(
        s,
        c.countedMinor,
        DateTime.now().millisecondsSinceEpoch,
        c.notes,
      ),
    );
    return _append(
      s.id,
      CajaCompartidaActualizadaPayload.eventType,
      p.toJson(),
      _refs(s.id),
    );
  });
  Future<void> finalizarCompartida({
    required String sessionId,
    required String proposalId,
    String? exceptionReason,
    String? adminPassword,
  }) async {
    final online = _online();
    await online.refresh();
    final s = await _shared(sessionId);
    if (s.shared!.isFinal &&
        s.shared!.selectedProposalId == proposalId &&
        s.shared!.exceptionReason == exceptionReason) {
      return;
    }
    if (s.shared!.isFinal) throw StateError('Esta caja ya fue finalizada.');
    final selected = s.shared!.proposals[proposalId];
    if (selected == null) throw StateError('Selecciona un corte provisional.');
    final original = CajaCerradaPayload.fromJson(
      Map<String, Object?>.from(selected['close'] as Map),
    );
    final exceptional = exceptionReason != null;
    if (exceptional && (adminPassword == null || adminPassword.isEmpty)) {
      throw StateError('Se requiere la contraseña de administrador.');
    }
    final p = CajaCompartidaActualizadaPayload(
      openingEventId: s.createdEventId!,
      action: exceptional ? 'exception' : 'reconcile',
      proposalId: proposalId,
      reason: exceptionReason,
      eventIds: s.shared!.finishes.values
          .map((x) => x['event_id'] as String)
          .toList(),
      close: await _snapshot(
        s,
        original.countedMinor,
        original.closedAtMs,
        original.notes,
      ),
    );
    await online.submit(
      _event(s.id, CajaCompartidaActualizadaPayload.eventType, p.toJson()),
      _refs(s.id),
      adminPassword: exceptional ? adminPassword : null,
    );
  }

  Future<CajaCerradaPayload> _snapshot(
    CashSessionProjection s,
    int counted,
    int at,
    String? notes,
  ) async {
    final movements = await store.movements(s.id);
    final incoming = movements
        .where((m) => m.direction == 'in')
        .fold(BigInt.zero, (n, m) => n + BigInt.from(m.amountMinor));
    final outgoing = movements
        .where((m) => m.direction == 'out')
        .fold(BigInt.zero, (n, m) => n + BigInt.from(m.amountMinor));
    final expected = BigInt.from(s.openingMinor) + incoming - outgoing;
    return CajaCerradaPayload(
      openingEventId: s.createdEventId!,
      closedAtMs: at,
      countedMinor: counted,
      incomeMinor: incoming.toString(),
      expenseMinor: outgoing.toString(),
      expectedMinor: expected.toString(),
      differenceMinor: (BigInt.from(counted) - expected).toString(),
      movements: movements,
      notes: notes,
    );
  }

  List<LocalEventRef> _refs(String id) => [
    LocalEventRef.affects(refType: 'cash_session', refId: id),
    LocalEventRef.uses(refType: 'cash_session', refId: id),
  ];
  SyncEvent _event(String id, String type, Map<String, Object?> payload) {
    if (context.deviceId.trim().isEmpty || context.userId.trim().isEmpty) {
      throw StateError('Contexto inválido.');
    }
    return SyncEvent(
      eventId: const Uuid().v4(),
      aggregateType: 'cash_session',
      aggregateId: id,
      eventType: type,
      deviceId: context.deviceId,
      userId: context.userId,
      createdAtLocal: DateTime.now().toUtc(),
      baseVersion: 1,
      payload: payload,
    );
  }

  Future<String> _append(
    String id,
    String type,
    Map<String, Object?> payload,
    List<LocalEventRef> refs,
  ) async {
    if (context.deviceId.trim().isEmpty ||
        context.userId.trim().isEmpty ||
        refs.any((r) => r.refId.trim().isEmpty)) {
      throw StateError('Contexto o referencias inválidos.');
    }
    final eventId = const Uuid().v4();
    await events.appendAndApply(
      SyncEvent(
        eventId: eventId,
        aggregateType: CajaAbiertaPayload.aggregateType,
        aggregateId: id,
        eventType: type,
        deviceId: context.deviceId,
        userId: context.userId,
        createdAtLocal: DateTime.now().toUtc(),
        baseVersion: 1,
        payload: payload,
      ),
      refs: refs,
    );
    return eventId;
  }
}
