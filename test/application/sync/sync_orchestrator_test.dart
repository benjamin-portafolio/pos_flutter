import 'package:pos_flutter/application/sync/sync_activity.dart';
import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/sync/models/sync_events_available_notice.dart';
import 'package:pos_flutter/application/sync/models/sync_preflight_report.dart';
import 'package:pos_flutter/application/sync/models/sync_pull_report.dart';
import 'package:pos_flutter/application/sync/models/sync_push_report.dart';
import 'package:pos_flutter/application/sync/models/pending_revalidation_report.dart';
import 'package:pos_flutter/application/sync/sync_health_service.dart';
import 'package:pos_flutter/application/sync/sync_conflict_report_service.dart';
import 'package:pos_flutter/application/sync/sync_orchestrator.dart';
import 'package:pos_flutter/application/sync/sync_preflight_service.dart';
import 'package:pos_flutter/application/sync/sync_pull_service.dart';
import 'package:pos_flutter/application/sync/sync_push_service.dart';
import 'package:pos_flutter/application/sync/sync_socket_listener.dart';

void main() {
  late _FakeSyncPreflightService preflightService;
  late _FakeSyncPullService pullService;
  late _FakeSyncSocketListener socketListener;
  late SyncOrchestrator orchestrator;
  late SyncActivity activity;
  late List<String> steps;

  setUp(() {
    preflightService = _FakeSyncPreflightService();
    pullService = _FakeSyncPullService();
    socketListener = _FakeSyncSocketListener();
    activity = SyncActivity();
    steps = [];
    preflightService.steps = steps;
    pullService.steps = steps;
    orchestrator = SyncOrchestrator(
      activity: activity,
      healthService: _FakeSyncHealthService(),
      preflightService: preflightService,
      conflictReportService: _FakeSyncConflictReportService()..steps = steps,
      pullService: pullService,
      pushService: _FakeSyncPushService()..steps = steps,
      socketListener: socketListener,
    );
  });

  tearDown(() async {
    orchestrator.stopRealtimeListener();
    await socketListener.dispose();
    activity.dispose();
  });

  test('reconexion websocket dispara pull de eventos disponibles', () async {
    orchestrator.startRealtimeListener();

    socketListener.emitConnectionEstablished();
    await pullService.nextPullAvailable;

    expect(socketListener.startCount, 1);
    expect(pullService.pullAvailableCount, 1);
    expect(pullService.pullIfBehindTargets, isEmpty);
  });

  test('aviso realtime conserva pull incremental por secuencia', () async {
    orchestrator.startRealtimeListener();

    socketListener.emitEventsAvailable(latestServerSequence: 9);
    await pullService.nextPullIfBehind;

    expect(pullService.pullAvailableCount, 0);
    expect(pullService.pullIfBehindTargets, [9]);
  });

  test(
    'pull completo vacío confirma verificación; un fallo la invalida',
    () async {
      expect(activity.hasVerification, isFalse);
      await orchestrator.pullAvailableEvents();
      expect(activity.hasVerification, isTrue);
      pullService.failure = StateError('No se pudo aplicar');
      await expectLater(orchestrator.pullAvailableEvents(), throwsStateError);
      expect(activity.hasVerification, isFalse);
      expect(activity.error, contains('No se pudo aplicar'));
    },
  );

  test(
    'fallo de aplicación en realtime se conserva sin escapar al stream',
    () async {
      pullService.failure = StateError('Evento incompatible');
      final finished = Completer<void>();
      activity.addListener(() {
        if (!activity.isRunning &&
            activity.error != null &&
            !finished.isCompleted) {
          finished.complete();
        }
      });
      orchestrator.startRealtimeListener();
      socketListener.emitConnectionEstablished();
      await finished.future;
      expect(activity.hasVerification, isFalse);
      expect(activity.error, contains('Evento incompatible'));
    },
  );

  test('push de pendientes propaga latestServerSequence a preflight', () async {
    await orchestrator.pushPendingEvents(latestServerSequence: 9);

    expect(preflightService.latestServerSequences, [9]);
    expect(pullService.pullAvailableCount, 1);
    expect(activity.hasVerification, isTrue);
  });

  test(
    'impacto parcial exige pull y revalidación antes de reportar o enviar',
    () async {
      preflightService.requiresPull = true;

      await orchestrator.pushPendingEvents();

      expect(steps, [
        'preflight',
        'pull',
        'revalidate',
        'conflicts',
        'push',
        'pull',
      ]);
      expect(activity.hasVerification, isTrue);
    },
  );

  test(
    'si falla el historial ordenado no reporta ni envía pendientes',
    () async {
      preflightService.requiresPull = true;
      pullService.failure = StateError('Falta un antecedente del servidor');

      await expectLater(orchestrator.pushPendingEvents(), throwsStateError);

      expect(steps, ['preflight', 'pull']);
      expect(activity.hasVerification, isFalse);
    },
  );

  test('si falla la revalidación posterior al pull tampoco envía', () async {
    preflightService.requiresPull = true;
    preflightService.revalidationFailure = StateError('No se pudo revalidar');

    await expectLater(orchestrator.pushPendingEvents(), throwsStateError);

    expect(steps, ['preflight', 'pull', 'revalidate']);
    expect(activity.hasVerification, isFalse);
  });
}

class _FakeSyncHealthService implements SyncHealthService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSyncPushService implements SyncPushService {
  List<String>? steps;
  @override
  Future<SyncPushReport> pushPendingEvents() async {
    steps?.add('push');
    return const SyncPushReport.empty();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSyncConflictReportService implements SyncConflictReportService {
  List<String>? steps;
  @override
  Future<SyncPushReport> reportLocalConflicts() async {
    steps?.add('conflicts');
    return const SyncPushReport.empty();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSyncPreflightService implements SyncPreflightService {
  List<String>? steps;
  bool requiresPull = false;
  Object? revalidationFailure;

  @override
  Future<PendingRevalidationReport> revalidatePendingEvents() async {
    steps?.add('revalidate');
    if (revalidationFailure != null) throw revalidationFailure!;
    return const PendingRevalidationReport(checked: 1, conflicts: 0);
  }

  @override
  Future<SyncPreflightReport> preflightPendingEvents({
    int maxEvents = SyncPreflightService.defaultMaxEvents,
    int? latestServerSequence,
  }) async {
    latestServerSequences.add(latestServerSequence);
    steps?.add('preflight');
    if (requiresPull) {
      return const SyncPreflightReport(
        skipped: false,
        pendingCount: 1,
        impactingEvents: 0,
        preflightSequence: 0,
        hasMore: false,
        requiresFullPullBeforePush: true,
        reason: 'ordered_history_required',
        localConflicts: 0,
      );
    }
    return const SyncPreflightReport.skipped(reason: 'no_pending_events');
  }

  final latestServerSequences = <int?>[];

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSyncPullService implements SyncPullService {
  List<String>? steps;
  Object? failure;
  final pullIfBehindTargets = <int>[];
  var pullAvailableCount = 0;
  Completer<void> _nextPullAvailable = Completer<void>();
  Completer<void> _nextPullIfBehind = Completer<void>();

  Future<void> get nextPullAvailable => _nextPullAvailable.future;

  Future<void> get nextPullIfBehind => _nextPullIfBehind.future;

  @override
  Future<SyncPullReport> pullAvailableEvents({
    int limit = SyncPullService.defaultLimit,
  }) async {
    steps?.add('pull');
    pullAvailableCount++;
    _completeAndResetPullAvailable();
    if (failure != null) throw failure!;
    return const SyncPullReport(total: 0, lastCursor: 0, hasMore: false);
  }

  @override
  Future<SyncPullReport> pullIfBehind(int latestServerSequence) async {
    pullIfBehindTargets.add(latestServerSequence);
    _completeAndResetPullIfBehind();
    return SyncPullReport(
      total: 0,
      lastCursor: latestServerSequence,
      hasMore: false,
    );
  }

  void _completeAndResetPullAvailable() {
    if (!_nextPullAvailable.isCompleted) {
      _nextPullAvailable.complete();
    }
    _nextPullAvailable = Completer<void>();
  }

  void _completeAndResetPullIfBehind() {
    if (!_nextPullIfBehind.isCompleted) {
      _nextPullIfBehind.complete();
    }
    _nextPullIfBehind = Completer<void>();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _FakeSyncSocketListener implements SyncSocketListener {
  final _eventsAvailableController =
      StreamController<SyncEventsAvailableNotice>.broadcast();
  final _connectionEstablishedController = StreamController<void>.broadcast();
  var startCount = 0;
  var stopCount = 0;
  var _isActive = false;

  @override
  bool get isActive => _isActive;

  @override
  Stream<SyncEventsAvailableNotice> get eventsAvailable =>
      _eventsAvailableController.stream;

  @override
  Stream<void> get connectionEstablished =>
      _connectionEstablishedController.stream;

  @override
  void start() {
    startCount++;
    _isActive = true;
  }

  @override
  void stop() {
    stopCount++;
    _isActive = false;
  }

  void emitConnectionEstablished() {
    _connectionEstablishedController.add(null);
  }

  void emitEventsAvailable({required int latestServerSequence}) {
    _eventsAvailableController.add(
      SyncEventsAvailableNotice(
        latestServerSequence: latestServerSequence,
        eventTypes: const ['espacio_creado'],
        sourceDeviceId: 'other_device',
      ),
    );
  }

  Future<void> dispose() async {
    await _eventsAvailableController.close();
    await _connectionEstablishedController.close();
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
