import 'dart:convert';
import '../models/sync_event.dart';
import '../payloads/caja_compartida_actualizada_payload.dart';
import '../payloads/caja_cerrada_payload.dart';
import '../projections/cash_projection_store.dart';

/// Applies accepted remote administration and offline acknowledgements/counts.
class SharedCashEventHandler {
  SharedCashEventHandler(this.store);
  final CashProjectionStore store;
  Future<void> apply(SyncEvent e) async {
    final p = CajaCompartidaActualizadaPayload.fromJson(e.payload);
    final s = await store.find(e.aggregateId);
    if (s?.shared == null || s!.createdEventId != p.openingEventId) {
      throw StateError('Caja compartida inexistente o apertura incorrecta.');
    }
    final state = s.shared!;
    if (s.lastEventId == e.eventId ||
        state.proposals.containsKey(e.eventId) ||
        state.finishes.values.any((x) => x['event_id'] == e.eventId) ||
        state.members.values.contains(e.eventId) ||
        state.finalEventId == e.eventId) {
      return;
    }
    if (p.action == 'subscribe') {
      if (e.serverSequence == null) {
        throw StateError('Suscribirse requiere confirmación del servidor.');
      }
      // The server froze membership in its authoritative order. A previously accepted
      // subscription may arrive after an optimistic offline count on this client.
      if (state.members.containsKey(e.deviceId)) {
        throw StateError(
          'La terminal ya tiene otra suscripción para esta sesión.',
        );
      }
      state.members[e.deviceId] = e.eventId;
    } else {
      if (!state.members.containsKey(e.deviceId)) {
        throw StateError('El dispositivo no participa en esta caja.');
      }
      if (p.action == 'finish') {
        if (state.finishes.containsKey(e.deviceId)) {
          throw StateError('El fin de operaciones ya existe.');
        }
        final own = await store.movementEventIds(s.id, e.deviceId);
        if (jsonEncode(own) != jsonEncode(p.eventIds)) {
          throw StateError(
            'El fin no incluye exactamente las operaciones de esta terminal.',
          );
        }
        state.finishes[e.deviceId] = {
          'event_id': e.eventId,
          'event_ids': p.eventIds,
        };
      } else if (p.action == 'propose') {
        if (state.isFinal) throw StateError('Esta sesión ya fue finalizada.');
        final actual = await store.movements(s.id);
        p.close!.verify(
          s.openingMinor,
          actual
              .where(
                (m) =>
                    p.close!.movements.any((x) => x.movementId == m.movementId),
              )
              .toList(),
        );
        state.proposals[e.eventId] = {
          'device_id': e.deviceId,
          'user_id': e.userId,
          'close': p.close!.toJson(),
        };
      } else {
        if (e.serverSequence == null) {
          throw StateError('Finalizar requiere confirmación del servidor.');
        }
        if (state.isFinal) throw StateError('Ya existe una finalización.');
        final selected = state.proposals[p.proposalId];
        if (selected == null) {
          throw StateError('No existe el conteo provisional seleccionado.');
        }
        final original = CajaCerradaPayload.fromJson(
          Map<String, Object?>.from(selected['close'] as Map),
        );
        if (original.countedMinor != p.close!.countedMinor ||
            original.closedAtMs != p.close!.closedAtMs) {
          throw StateError('El conteo original no puede cambiar.');
        }
        // A client may still hold unaccepted optimistic operations. Central verification is authoritative;
        // final snapshots remain immutable, and extra local movements remain separately visible.
        state.missingDevices = state.unconfirmed;
        if (p.action == 'reconcile' && state.missingDevices.isNotEmpty) {
          throw StateError('Faltan confirmaciones de participantes.');
        }
        state.finalEventId = e.eventId;
        state.selectedProposalId = p.proposalId;
        state.exceptionReason = p.reason;
      }
    }
    await store.saveShared(
      e,
      state,
      finalClose: state.finalEventId == e.eventId ? p.close : null,
    );
  }
}
