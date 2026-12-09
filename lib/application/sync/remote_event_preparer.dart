import 'payloads/customer_card_batch_issued_payload.dart';
import 'payloads/customer_card_assigned_payload.dart';
import 'payloads/loyalty_program_saved_payload.dart';
import 'payloads/supplier_order_layout_saved_payload.dart';
import 'supplier_order_operation.dart';
import 'payloads/recurso_inventario_eliminado_payload.dart';
import 'payloads/proveedor_creado_payload.dart';
import 'payloads/proveedor_actualizado_payload.dart';
import 'payloads/cliente_actualizado_payload.dart';
import 'payloads/movimiento_inventario_registrado_payload.dart';
import 'payloads/recurso_inventario_actualizado_payload.dart';
import 'payloads/recurso_inventario_creado_payload.dart';
import 'categoria_eliminada_conflict_projection_restorer.dart';
import 'models/sync_event.dart';
import 'payloads/categoria_eliminada_payload.dart';
import 'payloads/categoria_movida_payload.dart';
import 'payloads/producto_creado_payload.dart';
import 'payloads/producto_actualizado_payload.dart';
import 'sync_conflict_projection_cleaner.dart';
import 'sync_persistence.dart';

class RemoteEventPreparer {
  RemoteEventPreparer({
    required SyncPersistence syncPersistence,
    required CategoriaEliminadaConflictProjectionRestorer
    categoriaEliminadaConflictProjectionRestorer,
    required SyncConflictProjectionCleaner conflictProjectionCleaner,
  }) : _syncPersistence = syncPersistence,
       _categoriaEliminadaConflictProjectionRestorer =
           categoriaEliminadaConflictProjectionRestorer,
       _conflictProjectionCleaner = conflictProjectionCleaner;

  final SyncPersistence _syncPersistence;
  final CategoriaEliminadaConflictProjectionRestorer
  _categoriaEliminadaConflictProjectionRestorer;
  final SyncConflictProjectionCleaner _conflictProjectionCleaner;

  Future<void> prepare(SyncEvent officialEvent) async {
    final pending = await _syncPersistence.pendingEvents();
    final refs = await _syncPersistence.refsForEvents(
      pending.map((event) => event.eventId).toList(growable: false),
    );

    if (officialEvent.eventType == CustomerCardAssignedPayload.eventType) {
      for (final local in pending.reversed) {
        if (local.eventType == CustomerCardAssignedPayload.eventType &&
            local.aggregateId == officialEvent.aggregateId &&
            local.eventId != officialEvent.eventId) {
          await _conflictProjectionCleaner.hideConflictProjection(local);
          await _syncPersistence.updateEventSyncStatus(
            local.eventId,
            'conflict',
            rejectionReason:
                'La tarjeta fue asignada en otro dispositivo. Los puntos requieren revisión.',
          );
        }
      }
    }
    if (officialEvent.eventType == CustomerCardBatchIssuedPayload.eventType) {
      final winner = CustomerCardBatchIssuedPayload.fromJson(
        officialEvent.payload,
      );
      final codes = winner.cards.map((c) => c.code).toSet(),
          ids = winner.cards.map((c) => c.id).toSet();
      for (final local in pending.reversed) {
        if (local.eventType != CustomerCardBatchIssuedPayload.eventType ||
            local.eventId == officialEvent.eventId) {
          continue;
        }
        final p = CustomerCardBatchIssuedPayload.fromJson(local.payload);
        if (p.intentId != winner.intentId &&
            !p.cards.any((c) => codes.contains(c.code) || ids.contains(c.id))) {
          continue;
        }
        await _conflictProjectionCleaner.hideConflictProjection(local);
        await _syncPersistence.updateEventSyncStatus(
          local.eventId,
          'conflict',
          rejectionReason:
              'Intención o código ocupado oficialmente. El PDF local se conserva solo como evidencia; no lo imprimas.',
        );
      }
    }
    // Undo dependent layouts before a pending catalog projection is replaced.
    final failedCatalog = <String>{
      for (final local in pending)
        if (local.eventId != officialEvent.eventId &&
            local.aggregateType == officialEvent.aggregateType &&
            local.aggregateId == officialEvent.aggregateId &&
            {'product', 'supplier'}.contains(local.aggregateType))
          local.eventId,
    };
    for (final local in pending) {
      if (local.eventType != SupplierOrderLayoutSavedPayload.eventType) {
        continue;
      }
      final p = SupplierOrderLayoutSavedPayload.fromJson(local.payload);
      if ([
        ...p.dependencyEventIds,
        ?p.baseEventId,
      ].any(failedCatalog.contains)) {
        failedCatalog.add(local.eventId);
      }
    }
    for (final local in pending.reversed) {
      if (local.eventType != SupplierOrderLayoutSavedPayload.eventType ||
          !failedCatalog.contains(local.eventId)) {
        continue;
      }
      await _conflictProjectionCleaner.hideConflictProjection(local);
      await _syncPersistence.updateEventSyncStatus(
        local.eventId,
        'conflict',
        rejectionReason: 'El catálogo usado para ordenar cambió oficialmente.',
      );
    }

    if (SupplierOrderOperation.eventTypes.contains(officialEvent.eventType)) {
      for (final local in pending.reversed) {
        if (local.aggregateType != 'supplier_order' ||
            local.aggregateId != officialEvent.aggregateId ||
            local.eventId == officialEvent.eventId) {
          continue;
        }
        await _conflictProjectionCleaner.hideConflictProjection(local);
        await _syncPersistence.updateEventSyncStatus(
          local.eventId,
          'conflict',
          rejectionReason:
              'El pedido cambió oficialmente; revisa la intención local.',
        );
      }
    }
    if (officialEvent.eventType == SupplierOrderLayoutSavedPayload.eventType) {
      for (final local in pending.reversed) {
        if (local.aggregateType !=
                SupplierOrderLayoutSavedPayload.aggregateType ||
            local.aggregateId != officialEvent.aggregateId ||
            local.eventId == officialEvent.eventId) {
          continue;
        }
        await _conflictProjectionCleaner.hideConflictProjection(local);
        await _syncPersistence.updateEventSyncStatus(
          local.eventId,
          'conflict',
          rejectionReason: 'El orden del proveedor cambió en otro dispositivo.',
        );
      }
    }
    if (officialEvent.eventType == LoyaltyProgramSavedPayload.eventType) {
      for (final local in pending.reversed) {
        if (local.aggregateType != LoyaltyProgramSavedPayload.aggregateType ||
            local.eventId == officialEvent.eventId) {
          continue;
        }
        await _conflictProjectionCleaner.hideConflictProjection(local);
        await _syncPersistence.updateEventSyncStatus(
          local.eventId,
          'conflict',
          rejectionReason: 'El programa cambió en otro dispositivo.',
        );
      }
    }
    // Remove only the losing projection for the same intention before applying the official one.
    // Different batches that collide by code fail closed; their printed identities are never regenerated.
    final officialResources = switch (officialEvent.eventType) {
      ProductoCreadoPayload.eventType => ProductoCreadoPayload.fromJson(
        officialEvent.payload,
      ).dependenciasInventario.map((d) => d.refId).toSet(),
      ProductoActualizadoPayload.eventType =>
        ProductoActualizadoPayload.fromJson(
          officialEvent.payload,
        ).after.dependenciasInventario.map((d) => d.refId).toSet(),
      _ => <String>{},
    };
    for (final local in pending.reversed) {
      if (local.eventType != RecursoInventarioEliminadoPayload.eventType ||
          !officialResources.contains(local.aggregateId)) {
        continue;
      }
      await _conflictProjectionCleaner.hideConflictProjection(local);
      await _syncPersistence.updateEventSyncStatus(
        local.eventId,
        'conflict',
        rejectionReason:
            'Un artículo oficial utiliza el recurso que se intentó eliminar.',
      );
    }

    if (officialEvent.aggregateType ==
        RecursoInventarioCreadoPayload.aggregateType) {
      // Restaurar primero la cadena optimista en orden inverso. El handler
      // oficial exige su base; revalidar después de aplicarlo sería demasiado
      // tarde. Los ecos ya aplicados se resuelven antes de este preparador.
      for (final local in pending.reversed) {
        if (local.aggregateId != officialEvent.aggregateId ||
            local.eventId == officialEvent.eventId ||
            (local.eventType !=
                    MovimientoInventarioRegistradoPayload.eventType &&
                local.eventType !=
                    RecursoInventarioActualizadoPayload.eventType &&
                local.eventType !=
                    RecursoInventarioEliminadoPayload.eventType)) {
          continue;
        }
        await _conflictProjectionCleaner.hideConflictProjection(local);
        await _syncPersistence.updateEventSyncStatus(
          local.eventId,
          'conflict',
          rejectionReason:
              'El recurso cambió oficialmente desde la base local.',
        );
      }
    }

    if (officialEvent.eventType == ProveedorCreadoPayload.eventType) {
      final failed = <String>{
        for (final local in pending)
          if (local.eventType == ProveedorCreadoPayload.eventType &&
              local.aggregateId == officialEvent.aggregateId &&
              local.eventId != officialEvent.eventId)
            local.eventId,
      };
      for (final local in pending) {
        final dependencies = switch (local.eventType) {
          ProveedorActualizadoPayload.eventType => [
            ProveedorActualizadoPayload.fromJson(local.payload).baseEventId,
          ],
          ProductoCreadoPayload.eventType =>
            ProductoCreadoPayload.fromJson(local.payload)
                .dependenciasProveedores
                .map((d) => d.dependsOnEventId)
                .whereType<String>(),
          ProductoActualizadoPayload.eventType =>
            ProductoActualizadoPayload.fromJson(
              local.payload,
            ).dependencyEventIds,
          _ => const <String>[],
        };
        if (dependencies.any(failed.contains)) failed.add(local.eventId);
      }
      for (final local in pending.reversed.where(
        (e) => failed.contains(e.eventId),
      )) {
        await _conflictProjectionCleaner.hideConflictProjection(local);
        await _syncPersistence.updateEventSyncStatus(
          local.eventId,
          'conflict',
          rejectionReason:
              'El alta local del proveedor o su base entró en conflicto.',
        );
      }
    }
    if (officialEvent.aggregateType ==
        ProveedorActualizadoPayload.aggregateType) {
      for (final local in pending.reversed) {
        if (local.eventType != ProveedorActualizadoPayload.eventType ||
            local.aggregateId != officialEvent.aggregateId ||
            local.eventId == officialEvent.eventId) {
          continue;
        }
        await _conflictProjectionCleaner.hideConflictProjection(local);
        await _syncPersistence.updateEventSyncStatus(
          local.eventId,
          'conflict',
          rejectionReason:
              'El proveedor cambió oficialmente desde la base local.',
        );
      }
    }
    if (officialEvent.aggregateType ==
        ClienteActualizadoPayload.aggregateType) {
      for (final local in pending.reversed) {
        if (local.eventType != ClienteActualizadoPayload.eventType ||
            local.aggregateId != officialEvent.aggregateId ||
            local.eventId == officialEvent.eventId) {
          continue;
        }
        await _conflictProjectionCleaner.hideConflictProjection(local);
        await _syncPersistence.updateEventSyncStatus(
          local.eventId,
          'conflict',
          rejectionReason:
              'El cliente cambió oficialmente desde la base local.',
        );
      }
    }
    final officialProducts = <String>{
      if (officialEvent.aggregateType == 'product') officialEvent.aggregateId,
      if (officialEvent.eventType == CategoriaEliminadaPayload.eventType)
        ...CategoriaEliminadaPayload.fromJson(
          officialEvent.payload,
        ).productosVinculados.map((p) => p.productoId),
    };
    for (final local in pending.reversed) {
      if (local.eventType != ProductoActualizadoPayload.eventType ||
          local.eventId == officialEvent.eventId) {
        continue;
      }
      final payload = ProductoActualizadoPayload.fromJson(local.payload);
      final categoryRemoved =
          officialEvent.eventType == CategoriaEliminadaPayload.eventType &&
          payload.after.categoriaId == officialEvent.aggregateId;
      if (!officialProducts.contains(local.aggregateId) && !categoryRemoved) {
        continue;
      }
      await _conflictProjectionCleaner.hideConflictProjection(local);
      await _syncPersistence.updateEventSyncStatus(
        local.eventId,
        'conflict',
        rejectionReason:
            'El artículo o sus dependencias cambiaron oficialmente.',
      );
    }
    final preparedConflictIds = <String>{};
    final officialRefKeys = _officialRefKeys(officialEvent);
    for (final local in pending) {
      if (local.eventType != CategoriaEliminadaPayload.eventType) continue;
      final affected =
          officialEvent.eventType == ProductoCreadoPayload.eventType
          ? ProductoCreadoPayload.fromJson(officialEvent.payload).categoriaId ==
                    local.aggregateId ||
                refs.any(
                  (ref) =>
                      ref.eventId == local.eventId &&
                      officialRefKeys.contains('${ref.refType}:${ref.refId}'),
                )
          : refs.any(
              (ref) =>
                  ref.eventId == local.eventId &&
                  officialRefKeys.contains('${ref.refType}:${ref.refId}'),
            );
      if (!affected) continue;

      await _categoriaEliminadaConflictProjectionRestorer.restore(local);
      await _syncPersistence.updateEventSyncStatus(
        local.eventId,
        'conflict',
        rejectionReason:
            'La categoría o el orden cambió oficialmente antes de eliminarse.',
      );
      preparedConflictIds.add(local.eventId);
    }

    if (officialEvent.eventType != CategoriaEliminadaPayload.eventType) {
      return;
    }
    final officialPayload = CategoriaEliminadaPayload.fromJson(
      officialEvent.payload,
    );
    final categoryIds = {
      officialEvent.aggregateId,
      ...officialPayload.categoriasDesplazadas.map(
        (category) => category.categoriaId,
      ),
    };
    for (final local in pending) {
      if (preparedConflictIds.contains(local.eventId)) continue;
      if (local.eventType == ProductoCreadoPayload.eventType) {
        final payload = ProductoCreadoPayload.fromJson(local.payload);
        if (payload.categoriaId != officialEvent.aggregateId) continue;
      } else {
        final affectsOrder = refs.any(
          (ref) =>
              ref.eventId == local.eventId &&
              (ref.refType == 'category' && categoryIds.contains(ref.refId) ||
                  ref.refType == 'product' &&
                      officialPayload.productosVinculados.any(
                        (product) => product.productoId == ref.refId,
                      )),
        );
        if (!affectsOrder) continue;
      }

      await _conflictProjectionCleaner.hideConflictProjection(local);
      await _syncPersistence.updateEventSyncStatus(
        local.eventId,
        'conflict',
        rejectionReason:
            'La categoría del artículo fue eliminada oficialmente.',
      );
    }
  }

  Set<String> _officialCategoryIds(SyncEvent event) {
    switch (event.eventType) {
      case CategoriaEliminadaPayload.eventType:
        final payload = CategoriaEliminadaPayload.fromJson(event.payload);
        return {
          event.aggregateId,
          if (payload.resolucionProductos.categoriaDestino != null)
            payload.resolucionProductos.categoriaDestino!.categoriaId,
          ...payload.categoriasDesplazadas.map(
            (category) => category.categoriaId,
          ),
        };
      case CategoriaMovidaPayload.eventType:
        final payload = CategoriaMovidaPayload.fromJson(event.payload);
        return {event.aggregateId, payload.categoriaDesplazadaId};
      case ProductoActualizadoPayload.eventType:
        final payload = ProductoActualizadoPayload.fromJson(event.payload);
        return {?payload.before.categoriaId, ?payload.after.categoriaId};
      case ProductoCreadoPayload.eventType:
        final payload = ProductoCreadoPayload.fromJson(event.payload);
        final categoryId = payload.categoriaId;
        return categoryId == null ? const <String>{} : {categoryId};
      default:
        return event.aggregateType == 'category'
            ? {event.aggregateId}
            : const <String>{};
    }
  }

  Set<String> _officialRefKeys(SyncEvent event) {
    final keys = _officialCategoryIds(
      event,
    ).map((id) => 'category:$id').toSet();
    if (event.eventType == CategoriaEliminadaPayload.eventType) {
      final payload = CategoriaEliminadaPayload.fromJson(event.payload);
      keys.addAll(
        payload.productosVinculados.map(
          (product) => 'product:${product.productoId}',
        ),
      );
    } else if (event.aggregateType == 'product') {
      keys.add('product:${event.aggregateId}');
    }
    return keys;
  }
}
