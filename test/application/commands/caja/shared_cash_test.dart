import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:uuid/uuid.dart';
import 'package:pos_flutter/application/commands/caja/cerrar_caja_command.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/sync/models/sync_event.dart';
import 'package:pos_flutter/application/sync/payloads/caja_abierta_payload.dart';
import 'package:pos_flutter/application/sync/payloads/caja_compartida_actualizada_payload.dart';
import 'package:pos_flutter/data/repositories/cash_repository_impl.dart';
import '../../../support/cash_harness.dart';
import '../../../support/cash_sync_harness.dart';

void main() {
  late CashHarness a, b;
  late CashSyncHarness sa, sb;
  var sequence = 0;
  SyncEvent remote(
    String session,
    String writer,
    String type,
    Map<String, Object?> payload,
  ) => SyncEvent(
    eventId: const Uuid().v4(),
    aggregateType: 'cash_session',
    aggregateId: session,
    eventType: type,
    deviceId: writer,
    userId: 'user',
    createdAtLocal: DateTime.now().toUtc(),
    createdAtServer: DateTime.now().toUtc(),
    serverSequence: ++sequence,
    baseVersion: 1,
    deliveryStatus: 'delivered',
    payload: payload,
  );
  Future<SyncEvent> opening() async {
    final e = remote(
      const Uuid().v4(),
      'a',
      CajaAbiertaPayload.eventType,
      CajaAbiertaPayload(
        openingMinor: 10000,
        openedAtMs: 1,
        sharedName: 'Mostrador',
      ).toJson(),
    );
    await sa.applier.applySyncedEvents([e]);
    await sb.applier.applySyncedEvents([e]);
    final sub = remote(
      e.aggregateId,
      'b',
      CajaCompartidaActualizadaPayload.eventType,
      CajaCompartidaActualizadaPayload(
        openingEventId: e.eventId,
        action: 'subscribe',
      ).toJson(),
    );
    await sa.applier.applySyncedEvents([sub]);
    await sb.applier.applySyncedEvents([sub]);
    return e;
  }

  Future<List<SyncEvent>> pending(CashHarness h) =>
      h.persistence.pendingEvents();
  Future<void> deliver(CashHarness from, CashSyncHarness to) async {
    final events = await pending(from);
    await to.applier.applySyncedEvents(
      events
          .map(
            (e) => e.copyWith(
              serverSequence: ++sequence,
              createdAtServer: DateTime.now().toUtc(),
              deliveryStatus: 'delivered',
            ),
          )
          .toList(),
    );
  }

  setUp(() {
    sequence = 0;
    a = CashHarness(device: 'a');
    b = CashHarness(device: 'b');
    final client = MockClient((_) async => http.Response('{}', 200));
    addTearDown(client.close);
    sa = CashSyncHarness(a, client);
    sb = CashSyncHarness(b, client);
  });
  tearDown(() async {
    await a.dispose();
    await b.dispose();
  });
  test(
    'dos SQLite offline: venta tardía conserva sesión, conteo y diferencia original',
    () async {
      final o = await opening();
      await a.entry(amount: 1000);
      final c = await a.cash.proponerCorte(
        CerrarCajaCommand(sessionId: o.aggregateId, countedMinor: 11200),
      );
      final before = (await a.cashStore.find(
        o.aggregateId,
      ))!.shared!.proposals[c]!;
      expect((before['close'] as Map)['expected_minor'], '11000');
      await expectLater(a.entry(), throwsStateError);
      await b.entry(amount: 200);
      await b.cash.terminarOperaciones(o.aggregateId);
      await deliver(b, sa);
      await deliver(a, sb);
      final after = (await a.cashStore.find(o.aggregateId))!;
      expect(after.shared!.unconfirmed, isEmpty);
      expect(after.shared!.proposals[c], before);
      final model = (await CashRepositoryImpl(
        a.db,
      ).watchSessions().first).single;
      expect(model.isProvisional, true);
      expect(model.currentExpectedMinor, BigInt.from(11200));
      expect(
        (model.shared!.proposals[c]!['close'] as Map)['difference_minor'],
        '200',
      );
    },
  );
  test(
    'cierre simultáneo conserva conteos de ambos dispositivos y reintento de fin es idempotente',
    () async {
      final o = await opening();
      final ca = await a.cash.proponerCorte(
        CerrarCajaCommand(sessionId: o.aggregateId, countedMinor: 10000),
      );
      final cb = await b.cash.proponerCorte(
        CerrarCajaCommand(sessionId: o.aggregateId, countedMinor: 9000),
      );
      await deliver(a, sb);
      await deliver(b, sa);
      expect(
        (await a.cashStore.find(o.aggregateId))!.shared!.proposals.keys.toSet(),
        {ca, cb},
      );
      final count = (await pending(a)).length;
      await a.cash.terminarOperaciones(o.aggregateId);
      expect((await pending(a)).length, count);
    },
  );
  test(
    'standalone rechaza compartida sin activar red y mantiene eventos sin refs',
    () async {
      a.config.update(a.config.config.copyWith(mode: AppMode.standalone));
      await expectLater(
        a.cash.abrirCompartida(
          sessionId: const Uuid().v4(),
          name: 'Caja',
          openingMinor: 0,
        ),
        throwsStateError,
      );
      final id = await a.open();
      await a.entry();
      await a.cash.cerrar(
        CerrarCajaCommand(sessionId: id, countedMinor: 12500),
      );
      expect(await a.db.select(a.db.eventRefs).get(), isEmpty);
      expect(
        (await a.db.select(a.db.events).get()).every(
          (e) => e.deliveryStatus == 'not_required',
        ),
        true,
      );
    },
  );
  test(
    'suscripción local sin servidor se rechaza, no queda participación fantasma',
    () async {
      final o = await opening();
      final e = remote(
        o.aggregateId,
        'c',
        CajaCompartidaActualizadaPayload.eventType,
        CajaCompartidaActualizadaPayload(
          openingEventId: o.eventId,
          action: 'subscribe',
        ).toJson(),
      );
      final local = SyncEvent(
        eventId: e.eventId,
        aggregateType: e.aggregateType,
        aggregateId: e.aggregateId,
        eventType: e.eventType,
        deviceId: e.deviceId,
        userId: e.userId,
        createdAtLocal: e.createdAtLocal,
        baseVersion: 1,
        payload: e.payload,
      );
      await expectLater(a.cashHandler.apply(local), throwsStateError);
      expect(
        (await a.cashStore.find(
          o.aggregateId,
        ))!.shared!.members.containsKey('c'),
        false,
      );
    },
  );
}
