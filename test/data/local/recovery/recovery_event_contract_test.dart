import 'package:pos_flutter/application/sync/payloads/caja_compartida_actualizada_payload.dart';
import 'package:pos_flutter/application/sync/payloads/caja_cerrada_payload.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/recovery/recovery_event_contract.dart';
import 'package:pos_flutter/application/sync/payloads/recurso_inventario_creado_payload.dart';

void main() {
  const opening = '10000000-0000-4000-8000-000000000001';
  const proposal = '10000000-0000-4000-8000-000000000002';
  const evidence = '10000000-0000-4000-8000-000000000003';
  for (final action in [
    'subscribe',
    'finish',
    'propose',
    'reconcile',
    'exception',
  ]) {
    test('recuperación conserva contrato y dependencias de caja $action', () {
      final payload = CajaCompartidaActualizadaPayload(
        openingEventId: opening,
        action: action,
        eventIds: action == 'finish' ? [evidence] : [],
        proposalId: ['reconcile', 'exception'].contains(action)
            ? proposal
            : null,
        reason: action == 'exception' ? 'Cierre autorizado' : null,
        close: ['propose', 'reconcile', 'exception'].contains(action)
            ? CajaCerradaPayload(
                openingEventId: opening,
                closedAtMs: 1794153600000,
                countedMinor: 0,
                incomeMinor: '0',
                expenseMinor: '0',
                expectedMinor: '0',
                differenceMinor: '0',
                movements: [],
              )
            : null,
      );
      expect(
        RecoveryEventContract.supports(
          CajaCompartidaActualizadaPayload.eventType,
        ),
        isTrue,
      );
      RecoveryEventContract.assertAggregate(
        CajaCompartidaActualizadaPayload.eventType,
        'cash_session',
      );
      expect(
        RecoveryEventContract.dependencies(
          CajaCompartidaActualizadaPayload.eventType,
          payload.toJson(),
        ),
        unorderedEquals(payload.dependencyEventIds),
      );
      expect(
        () => RecoveryEventContract.dependencies(
          CajaCompartidaActualizadaPayload.eventType,
          {...payload.toJson(), 'unknown': null},
        ),
        throwsFormatException,
      );
    });
  }

  Map<String, Object?> payload() => {
    'inventory_item': {
      'inventory_item_id': '10000000-0000-4000-8000-000000000001',
      'name': 'Recurso legado',
      'default_unit_id': '10000000-0000-4000-8000-000000000002',
      'origin_variant_id': null,
    },
  };
  test(
    'legacy absence of initial movement and explicit unknown origin are admitted intact',
    () {
      final original = payload();
      expect(
        RecoveryEventContract.dependencies(
          RecursoInventarioCreadoPayload.eventType,
          original,
        ),
        isEmpty,
      );
      expect(
        (original['inventory_item'] as Map).containsKey('origin_variant_id'),
        isTrue,
      );
      expect(original.containsKey('initial_movement'), isFalse);
    },
  );
  test('unknown null payload fields are still rejected', () {
    for (final key in ['token', 'cash']) {
      final original = payload()..[key] = null;
      expect(
        () => RecoveryEventContract.dependencies(
          RecursoInventarioCreadoPayload.eventType,
          original,
        ),
        throwsFormatException,
      );
    }
  });
}
