import 'dart:math';
import '../../../domain/customer_cards/customer_card_code.dart';
import 'package:uuid/uuid.dart';
import '../../../domain/customer_cards/customer_card.dart';
import '../../../domain/customer_cards/customer_card_batch.dart';
import '../../../domain/customer_cards/customer_card_snapshot.dart';
import '../../sync/local_event_store.dart';
import '../../sync/models/sync_event.dart';
import '../../sync/payloads/customer_card_batch_issued_payload.dart';
import '../../sync/payloads/loyalty_program_saved_payload.dart';
import '../../sync/projections/customer_card_store.dart';
import '../../sync/supplier_replenishment_availability.dart';
import '../../sync/synced_event_history.dart';
import '../local_command_context.dart';
import 'issue_customer_cards_command.dart';
import 'save_loyalty_program_command.dart';

class CustomerCardCommandService {
  CustomerCardCommandService({
    required this.store,
    required this.events,
    required this.context,
    required this.availability,
    required this.history,
    String Function()? newCode,
  }) : newCode = newCode ?? _randomCode;
  final CustomerCardStore store;
  final LocalEventStore events;
  final LocalCommandContext context;
  final SupplierReplenishmentAvailability availability;
  final SyncedEventHistory history;
  final String Function() newCode;
  static String _randomCode() {
    final r = Random.secure();
    return 'TC${List.generate(CustomerCardCode.digits, (_) => r.nextInt(10)).join()}';
  }

  Future<CustomerCardBatch> issue(
    IssueCustomerCardsCommand c,
  ) => store.atomic(() async {
    final existing = await store.batch(c.intentId);
    if (existing != null) {
      if (existing.cards.length != c.count ||
          existing.snapshot.paper != c.paper ||
          existing.snapshot.businessName != c.businessName.trim()) {
        throw StateError(
          'La intención ya existe con otros parámetros. Abre el lote guardado.',
        );
      }
      return existing;
    }
    await availability.requireCompatible(
      capability: CustomerCardBatchIssuedPayload.shortCodeCapability,
      operation: 'emitir tarjetas de clientes',
    );
    if (c.count < 1 || c.count > 200) {
      throw const FormatException('Cantidad de tarjetas: 1–200.');
    }
    final p = CustomerCardBatchIssuedPayload(
      intentId: c.intentId,
      occurredAtMs: DateTime.now().millisecondsSinceEpoch,
      snapshot: CustomerCardSnapshot(
        businessName: c.businessName,
        paper: c.paper,
      ),
      cards: List.generate(
        c.count,
        (i) =>
            CustomerCard(id: const Uuid().v4(), code: newCode(), position: i),
      ),
    );
    final refs = [
      LocalEventRef.affects(
        refType: CustomerCardBatchIssuedPayload.aggregateType,
        refId: p.intentId,
      ),
      for (final card in p.cards) ...[
        LocalEventRef.affects(refType: 'customer_card', refId: card.id),
        LocalEventRef.requiresUnique(
          refType: 'customer_card_code',
          refId: card.code,
        ),
      ],
    ];
    _validateRefs(refs);
    await events.appendAndApply(
      SyncEvent(
        eventId: const Uuid().v4(),
        aggregateType: CustomerCardBatchIssuedPayload.aggregateType,
        aggregateId: p.intentId,
        eventType: CustomerCardBatchIssuedPayload.eventType,
        deviceId: context.deviceId,
        userId: context.userId,
        baseVersion: 1,
        createdAtLocal: DateTime.fromMillisecondsSinceEpoch(p.occurredAtMs),
        payload: p.toJson(),
      ),
      refs: refs,
    );
    return (await store.batch(p.intentId))!;
  });
  Future<void> saveProgram(SaveLoyaltyProgramCommand c) => store.atomic(
    () async {
      await availability.requireCompatible(
        capability: LoyaltyProgramSavedPayload.capability,
        operation: 'configurar el programa de puntos',
      );
      final current = await store.program();
      if (current?.lastEventId != c.base?.lastEventId ||
          current?.version != c.base?.version) {
        throw StateError('El programa cambió. Vuelve a abrirlo.');
      }
      if (LoyaltyProgramSavedPayload.same(current?.program, c.program)) return;
      final p = LoyaltyProgramSavedPayload(
        baseEventId: current?.lastEventId,
        before: current?.program,
        after: c.program,
      );
      final base = p.baseEventId == null
          ? null
          : await history.eventById(p.baseEventId!);
      if (availability.config.config.isServerSync &&
          base != null &&
          !['pending', 'delivered'].contains(base.deliveryStatus)) {
        throw StateError('Resuelve el historial del programa antes de editar.');
      }
      final refs = [
        const LocalEventRef.affects(
          refType: LoyaltyProgramSavedPayload.aggregateType,
          refId: LoyaltyProgramSavedPayload.programId,
        ),
      ];
      _validateRefs(refs);
      await events.appendAndApply(
        SyncEvent(
          eventId: const Uuid().v4(),
          aggregateType: LoyaltyProgramSavedPayload.aggregateType,
          aggregateId: LoyaltyProgramSavedPayload.programId,
          eventType: LoyaltyProgramSavedPayload.eventType,
          deviceId: context.deviceId,
          userId: context.userId,
          baseVersion: current?.version ?? 1,
          baseServerSequence: base?.deliveryStatus == 'pending'
              ? null
              : current?.lastServerSequence,
          createdAtLocal: DateTime.now(),
          payload: p.toJson(),
        ),
        refs: refs,
      );
    },
  );
  static void _validateRefs(List<LocalEventRef> refs) {
    if (refs.any((r) => r.refType.isEmpty || r.refId.isEmpty) ||
        refs
                .map((r) => '${r.refType}:${r.refId}:${r.relationship}')
                .toSet()
                .length !=
            refs.length) {
      throw StateError('Referencias de tarjetas inválidas.');
    }
  }
}
