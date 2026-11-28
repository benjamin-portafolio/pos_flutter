import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';
import 'package:pos_flutter/application/commands/caja/caja_command_service.dart';
import 'package:pos_flutter/application/commands/caja/cerrar_caja_command.dart';
import 'package:pos_flutter/application/sync/sync_endpoint_config.dart';
import 'package:pos_flutter/data/repositories/http_shared_cash_online_gateway.dart';
import 'package:pos_flutter/data/repositories/cash_repository_impl.dart';
import '../test/support/cash_harness.dart';
import '../test/support/cash_sync_harness.dart';

void main() {
  test(
    'HTTP/PostgreSQL + dos SQLite: suscripción, corte offline, llegada tardía, conciliación y excepción autorizada',
    () async {
      final url = Platform.environment['CASH_E2E_URL'];
      expect(
        url,
        isNotNull,
        reason: 'Usar exclusivamente el servidor compartido de pruebas.',
      );
      final a = CashHarness(device: 'shared-a-${const Uuid().v4()}'),
          b = CashHarness(device: 'shared-b-${const Uuid().v4()}');
      final client = http.Client();
      addTearDown(a.dispose);
      addTearDown(b.dispose);
      addTearDown(client.close);
      final sa = CashSyncHarness(a, client, baseUrl: url!),
          sb = CashSyncHarness(b, client, baseUrl: url);
      HttpSharedCashOnlineGateway gateway(CashHarness h, CashSyncHarness s) =>
          HttpSharedCashOnlineGateway(
            config: h.config,
            endpoint: SyncEndpointConfig(initialBaseUrl: url),
            persistence: h.persistence,
            push: s.push,
            pull: s.pull,
            client: client,
          );
      final ga = gateway(a, sa), gb = gateway(b, sb);
      CajaCommandService commands(
        CashHarness h,
        HttpSharedCashOnlineGateway g,
      ) => CajaCommandService(
        store: h.cashStore,
        events: h.events,
        context: h.context,
        config: h.config,
        sharedOnline: g,
      );
      final ca = commands(a, ga), cb = commands(b, gb);
      final id = const Uuid().v4();
      await ca.abrirCompartida(
        sessionId: id,
        name: 'Mostrador HTTP',
        openingMinor: 10000,
      );
      // B's previous individual drawer started after A opened the shared one.
      // Participation order must use B's subscription, not the creator's opening time.
      final prior = await b.open(amount: 100);
      await b.cash.cerrar(
        CerrarCajaCommand(sessionId: prior, countedMinor: 100),
      );
      await gb.refresh();
      await cb.suscribir(id);
      await a.entry(amount: 1000);
      await b.entry(amount: 200);
      final count = await a.cash.proponerCorte(
        CerrarCajaCommand(sessionId: id, countedMinor: 11200),
      );
      await ga.refresh();
      await expectLater(
        ca.finalizarCompartida(sessionId: id, proposalId: count),
        throwsStateError,
      );
      await b.cash.terminarOperaciones(id);
      await gb.refresh();
      await ca.finalizarCompartida(sessionId: id, proposalId: count);
      await gb.refresh();
      for (final h in [a, b]) {
        final s = (await CashRepositoryImpl(
          h.db,
        ).watchSessions().first).singleWhere((s) => s.id == id);
        expect(s.isClosed, true);
        expect(s.expectedMinor, BigInt.from(11200));
        expect(s.differenceMinor, BigInt.zero);
        expect(
          (s.shared!.proposals[count]!['close'] as Map)['expected_minor'],
          '11000',
        );
        expect(
          (s.shared!.proposals[count]!['close'] as Map)['difference_minor'],
          '200',
        );
      }
      final exceptional = const Uuid().v4();
      await ca.abrirCompartida(
        sessionId: exceptional,
        name: 'Excepción HTTP',
        openingMinor: 0,
      );
      await cb.suscribir(exceptional);
      await b.entry(amount: 500);
      final provisional = await a.cash.proponerCorte(
        CerrarCajaCommand(sessionId: exceptional, countedMinor: 0),
      );
      await ga.refresh();
      await expectLater(
        ca.finalizarCompartida(
          sessionId: exceptional,
          proposalId: provisional,
          exceptionReason: 'Tablet fuera de alcance',
          adminPassword: 'incorrecta',
        ),
        throwsStateError,
      );
      await ca.finalizarCompartida(
        sessionId: exceptional,
        proposalId: provisional,
        exceptionReason: 'Tablet fuera de alcance',
        adminPassword: 'a' * 64,
      );
      await sb.pull.pullAvailableEvents();
      await b.cash.terminarOperaciones(exceptional);
      // The new individual drawer waits causally for the old participant's pending finish.
      final next = await b.open(amount: 100);
      await b.entry(amount: 50);
      await gb.refresh();
      expect((await b.cashStore.find(next))!.status, 'open');
      await ga.refresh();
      final state = (await CashRepositoryImpl(
        a.db,
      ).watchSessions().first).singleWhere((s) => s.id == exceptional);
      expect(state.expectedMinor, BigInt.zero);
      expect(state.currentExpectedMinor, BigInt.from(500));
      expect(state.shared!.exceptionReason, 'Tablet fuera de alcance');
      expect(state.movements.length, 1);
      expect(await a.persistence.pendingEvents(), isEmpty);
      expect(await b.persistence.pendingEvents(), isEmpty);
    },
  );
}
