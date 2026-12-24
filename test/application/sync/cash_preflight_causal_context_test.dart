import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pos_flutter/application/sync/models/sync_event.dart';
import 'package:pos_flutter/application/sync/payloads/caja_abierta_payload.dart';
import 'package:pos_flutter/application/sync/payloads/cash_binding_payload.dart';
import 'package:pos_flutter/application/sync/payloads/categoria_financiera_creada_payload.dart';
import 'package:pos_flutter/application/sync/payloads/movimiento_financiero_registrado_payload.dart';
import 'package:pos_flutter/application/sync/sync_activity.dart';
import 'package:pos_flutter/application/sync/sync_conflict_report_service.dart';
import 'package:pos_flutter/application/sync/sync_endpoint_config.dart';
import 'package:pos_flutter/application/sync/sync_health_service.dart';
import 'package:pos_flutter/application/sync/sync_orchestrator.dart';
import 'package:pos_flutter/application/sync/sync_socket_listener.dart';

import '../../support/cash_harness.dart';
import '../../support/cash_sync_harness.dart';

void main() {
  test(
    'caja local abierta: preflight sin apertura remota reproduce el error; '
    'pull ordenado lo resuelve sin duplicar efectivo ni perder pendientes',
    () async {
      final h = CashHarness(device: _localDevice);
      addTearDown(h.dispose);
      final db = h.db, history = h.persistence, cash = h.cashStore;
      final entries = h.entries;
      late Future<http.Response> Function(http.Request) respond;
      final client = MockClient((request) => respond(request));
      addTearDown(client.close);
      final sync = CashSyncHarness(h, client, baseUrl: 'http://sync.invalid');
      final remote = sync.applier;
      final category = _event(
        10,
        11,
        'financial_category',
        CategoriaFinancieraCreadaPayload.eventType,
        {'name': 'Otros ingresos', 'direction': 'in', 'nature': 'operating'},
        device: _remoteDevice,
        sequence: 1,
      );
      final localOpening = _opening(20, 21, _localDevice, 2);
      final remoteOpening = _opening(30, 31, _remoteDevice, 3);
      final incoming = _entry(40, 41, 42, remoteOpening, 2500, sequence: 4);
      final pending = _entry(50, 51, 52, localOpening, 1000);
      await remote.applySyncedEvents([
        category,
        localOpening,
      ], afterApply: () => history.updateLastFullPullServerSequence(2));
      await h.events.appendAndApply(
        pending,
        refs: MovimientoFinancieroRegistradoPayload.fromJson(
          pending.payload,
        ).refs(pending.aggregateId),
      );
      final before = await db.select(db.events).get();
      final refsBefore = await db.select(db.eventRefs).get();
      final movementsBefore = await db.select(db.cashMovements).get();
      final entriesBefore = await db.select(db.financialEntries).get();
      expect((await cash.current(_localDevice))!.id, localOpening.aggregateId);
      expect(await cash.find(remoteOpening.aggregateId), isNull);

      // Legacy preflight projected this subset directly. The exception must
      // come from the production cash handler, not from an HTTP/error stub.
      await expectLater(
        remote.applySyncedEvents([incoming]),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            'Abre una caja de esta terminal antes de registrar efectivo.',
          ),
        ),
      );
      expect(await db.select(db.events).get(), before);
      expect(await db.select(db.eventRefs).get(), refsBefore);
      expect(await db.select(db.cashMovements).get(), movementsBefore);
      expect(await db.select(db.financialEntries).get(), entriesBefore);
      expect(await history.lastFullPullServerSequence(), 2);

      final requests = <String>[];
      respond = (request) async {
        if (request.method == 'POST' && request.url.path == '/sync/preflight') {
          requests.add('preflight');
          return _response({
            'events': [_wire(incoming)], // Deliberately omits remoteOpening.
            'preflight_sequence': 4, 'has_more': false,
            'requires_full_pull_before_push': false, 'reason': null,
          });
        }
        if (request.method == 'GET' && request.url.path == '/sync/pull') {
          final since = int.parse(request.url.queryParameters['since']!);
          requests.add('pull:$since');
          switch (since) {
            case 2:
              // The fixed preflight has not projected or reclassified anything.
              expect(await db.select(db.events).get(), before);
              expect(await db.select(db.eventRefs).get(), refsBefore);
              expect(await history.lastPreflightServerSequence(), 0);
              return _response({
                'events': [_wire(remoteOpening)],
                'next_cursor': 3,
                'has_more': true,
              });
            case 3:
              expect(
                (await cash.find(remoteOpening.aggregateId))!.status,
                'open',
              );
              return _response({
                'events': [_wire(incoming)],
                'next_cursor': 4,
                'has_more': false,
              });
            case 4:
              return _response({
                'events': [_wire(pending.copyWith(serverSequence: 5))],
                'next_cursor': 5,
                'has_more': false,
              });
            case 5:
              return _response({
                'events': [],
                'next_cursor': 5,
                'has_more': false,
              });
          }
        }
        if (request.method == 'POST' && request.url.path == '/sync/push') {
          requests.add('push');
          // No push until the missing opening and its movement are applied.
          expect(await history.lastFullPullServerSequence(), 4);
          expect(await entries.findById(incoming.aggregateId), isNotNull);
          expect(await db.select(db.cashMovements).get(), hasLength(2));
          final body = jsonDecode(request.body) as Map;
          final sent = (body['events'] as List).single as Map;
          expect(sent['event_id'], pending.eventId);
          expect(sent['payload'], pending.payload);
          return _response({
            'results': [
              {
                'event_id': pending.eventId,
                'status': 'accepted',
                'server_sequence': 5,
                'server_time': _time.toIso8601String(),
              },
            ],
          });
        }
        fail('Unexpected HTTP request: ${request.method} ${request.url}');
      };
      final endpoint = SyncEndpointConfig(initialBaseUrl: sync.baseUrl);
      final pull = sync.pull;
      final socket = SyncSocketListener(
        endpointConfig: endpoint,
        commandContext: h.context,
        syncPersistence: history,
        allowsNetwork: () => false,
      );
      final activity = SyncActivity();
      addTearDown(activity.dispose);
      addTearDown(socket.stop);
      final orchestrator = SyncOrchestrator(
        activity: activity,
        healthService: SyncHealthService(
          endpointConfig: endpoint,
          client: client,
        ),
        preflightService: sync.preflight,
        pullService: pull,
        socketListener: socket,
        conflictReportService: SyncConflictReportService(
          syncPersistence: history,
          endpointConfig: endpoint,
          client: client,
        ),
        pushService: sync.push,
      );

      final report = await orchestrator.pushPendingEvents(
        latestServerSequence: 4,
      );

      expect(requests, ['preflight', 'pull:2', 'pull:3', 'push', 'pull:4']);
      expect(report.synced, 1);
      expect(report.conflicts, 0);
      expect(report.rejected, 0);
      expect(await history.pendingEvents(), isEmpty);
      final delivered = (await db.select(db.events).get()).singleWhere(
        (e) => e.eventId == pending.eventId,
      );
      final original = before.singleWhere((e) => e.eventId == pending.eventId);
      expect(delivered.deliveryStatus, 'delivered');
      expect(delivered.localSequence, original.localSequence);
      expect(delivered.payload, original.payload);
      expect(await history.lastFullPullServerSequence(), 5);
      expect(activity.hasVerification, isTrue);
      expect(activity.error, isNull);
      expect((await cash.current(_localDevice))!.id, localOpening.aggregateId);
      expect(
        (await cash.current(_remoteDevice))!.id,
        remoteOpening.aggregateId,
      );
      final movements = await db.select(db.cashMovements).get();
      expect(movements, hasLength(2));
      expect(
        movements
            .singleWhere((m) => m.sessionId == localOpening.aggregateId)
            .amountMinor,
        1000,
      );
      expect(
        movements
            .singleWhere((m) => m.sessionId == remoteOpening.aggregateId)
            .amountMinor,
        2500,
      );
      expect(await db.select(db.financialEntries).get(), hasLength(2));
      // A retry and the local echo cannot duplicate money or ledger entries.
      await pull.pullAvailableEvents();
      expect(await db.select(db.cashMovements).get(), movements);
      expect(await db.select(db.financialEntries).get(), hasLength(2));
      expect(await db.customSelect('PRAGMA foreign_key_check').get(), isEmpty);
    },
  );
}

const _localDevice = 'terminal-local';
const _remoteDevice = 'terminal-remota';
final _time = DateTime.utc(2026, 6, 9, 8);
String _id(int n) => '00000000-0000-4000-8000-${n.toString().padLeft(12, '0')}';

SyncEvent _event(
  int eventId,
  int aggregateId,
  String aggregateType,
  String eventType,
  Map<String, Object?> payload, {
  required String device,
  int? sequence,
}) => SyncEvent(
  eventId: _id(eventId),
  aggregateId: _id(aggregateId),
  aggregateType: aggregateType,
  eventType: eventType,
  deviceId: device,
  userId: 'cash-user',
  baseVersion: 1,
  createdAtLocal: _time,
  createdAtServer: sequence == null ? null : _time,
  serverSequence: sequence,
  deliveryStatus: sequence == null ? 'pending' : 'delivered',
  payload: payload,
);

SyncEvent _opening(int eventId, int session, String device, int sequence) =>
    _event(
      eventId,
      session,
      CajaAbiertaPayload.aggregateType,
      CajaAbiertaPayload.eventType,
      CajaAbiertaPayload(
        openingMinor: 0,
        openedAtMs: _time.millisecondsSinceEpoch,
      ).toJson(),
      device: device,
      sequence: sequence,
    );

SyncEvent _entry(
  int eventId,
  int entryId,
  int movementId,
  SyncEvent opening,
  int amount, {
  int? sequence,
}) => _event(
  eventId,
  entryId,
  MovimientoFinancieroRegistradoPayload.aggregateType,
  MovimientoFinancieroRegistradoPayload.eventType,
  MovimientoFinancieroRegistradoPayload.fromJson({
    'category_id': _id(11),
    'category_event_id': _id(10),
    'category_name_snapshot': 'Otros ingresos',
    'direction': 'in',
    'nature': 'operating',
    'amount_minor': amount,
    'currency': 'MXN',
    'method': 'cash',
    'occurred_at_ms': _time.millisecondsSinceEpoch,
    'cash': CashBindingPayload(
      sessionId: opening.aggregateId,
      openingEventId: opening.eventId,
      movementId: _id(movementId),
    ).toJson(),
  }).toJson(),
  device: opening.deviceId,
  sequence: sequence,
);

Map<String, Object?> _wire(SyncEvent e) => {
  ...e.toPushJson(),
  'server_sequence': e.serverSequence,
  'created_at_server': _time.toIso8601String(),
  'sync_status': 'synced',
};
http.Response _response(Map<String, Object?> body) => http.Response(
  jsonEncode(body),
  200,
  headers: {'content-type': 'application/json'},
);
