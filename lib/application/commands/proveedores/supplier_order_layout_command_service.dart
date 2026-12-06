import 'package:uuid/uuid.dart';
import '../../config/app_config_controller.dart';
import '../../sync/local_event_store.dart';
import '../../sync/models/sync_event.dart';
import '../../sync/payloads/supplier_order_layout_saved_payload.dart';
import '../../sync/projections/supplier_order_layout_store.dart';
import '../../sync/synced_event_history.dart';
import '../local_command_context.dart';
import 'save_supplier_order_layout_command.dart';

class SupplierOrderLayoutCommandService {
  SupplierOrderLayoutCommandService({
    required this.store,
    required this.events,
    required this.context,
    required this.config,
    required this.history,
    required this.requireCompatible,
  });
  final SupplierOrderLayoutStore store;
  final LocalEventStore events;
  final LocalCommandContext context;
  final AppConfigController config;
  final SyncedEventHistory history;
  final Future<void> Function() requireCompatible;
  Future<void> save(SaveSupplierOrderLayoutCommand command) async {
    await requireCompatible();
    await store.atomic(() async {
      final current = await store.find(command.supplierId), base = command.base;
      if (current?.lastEventId != base?.lastEventId ||
          current?.version != base?.version ||
          base != null && base.id != command.supplierId) {
        throw StateError('El orden cambió desde que abriste la configuración.');
      }
      final deps = await store.catalogDependencies(
        command.supplierId,
        command.variantIds,
        current?.variantIds ?? [],
      );
      final p = SupplierOrderLayoutSavedPayload(
        supplierId: command.supplierId,
        baseEventId: current?.lastEventId,
        before: current?.variantIds ?? [],
        after: command.variantIds,
        dependencyEventIds: deps,
      );
      if (SupplierOrderLayoutSavedPayload.same(p.before, p.after)) return;
      if (config.config.isServerSync) {
        for (final id in {...deps, ?p.baseEventId}) {
          final e = await history.eventById(id);
          if (e == null ||
              e.deliveryStatus == 'not_required' ||
              e.deliveryStatus == 'conflict' ||
              e.deliveryStatus == 'rejected') {
            throw StateError(
              'El catálogo o el orden requiere resolver su historial antes de sincronizar.',
            );
          }
        }
      }
      final baseEvent = p.baseEventId == null
          ? null
          : await history.eventById(p.baseEventId!);
      final refs = [
        LocalEventRef.affects(
          refType: SupplierOrderLayoutSavedPayload.aggregateType,
          refId: p.supplierId,
        ),
        LocalEventRef.uses(refType: 'supplier', refId: p.supplierId),
        for (final id in p.after)
          LocalEventRef.uses(refType: 'product_variant', refId: id),
      ];
      if (refs
              .map((r) => '${r.refType}:${r.refId}:${r.relationship}')
              .toSet()
              .length !=
          refs.length) {
        throw StateError('Referencias duplicadas.');
      }
      await events.appendAndApply(
        SyncEvent(
          eventId: const Uuid().v4(),
          aggregateType: SupplierOrderLayoutSavedPayload.aggregateType,
          aggregateId: p.supplierId,
          eventType: SupplierOrderLayoutSavedPayload.eventType,
          deviceId: context.deviceId,
          userId: context.userId,
          baseVersion: current?.version ?? 1,
          baseServerSequence: baseEvent?.deliveryStatus == 'pending'
              ? null
              : current?.lastServerSequence,
          createdAtLocal: DateTime.now(),
          payload: p.toJson(),
        ),
        refs: refs,
      );
    });
  }
}
