import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/sync/sync_network_gate.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/recovery/drift_empty_device_enrollment.dart';
import 'package:pos_flutter/data/local/recovery/drift_recovery_source_binder.dart';
import 'package:pos_flutter/data/local/recovery/http_connection_attempts.dart';
import 'package:pos_flutter/data/local/recovery/sync_installation_file_store.dart';

class _Connections extends HttpConnectionAttempts {
  _Connections(super.directory);
  final status = <String, Object?>{
    'status': 'ok',
    'server_mode': 'active',
    'sync_protocol': 2,
    'server_instance_id': '11111111-1111-4111-8111-111111111111',
    'generation_id': '22222222-2222-4222-8222-222222222222',
    'current_snapshot_available': true,
    'baseline_bootstrap_required': false,
  };
  var healthCalls = 0;
  final requests = <bool>[];
  @override
  Future<Map<String, Object?>> health(Uri destination) async {
    healthCalls++;
    return status;
  }

  @override
  Future<Map<String, Object?>> bootstrap(
    Uri destination,
    String server,
    String generation, {
    bool currentSnapshot = false,
  }) async {
    requests.add(currentSnapshot);
    return {'status': 'disabled'};
  }
}

void main() {
  late Directory directory;
  late AppDatabase db;
  late _Connections connections;
  late SyncNetworkGate network;
  late DriftEmptyDeviceEnrollment enrollment;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp(
      'current-bootstrap-decision-',
    );
    db = AppDatabase.forTesting(NativeDatabase.memory());
    connections = _Connections(Directory('${directory.path}/attempts'));
    network = SyncNetworkGate(isServerSync: () => true);
    enrollment = DriftEmptyDeviceEnrollment(
      connections: connections,
      binder: DriftRecoverySourceBinder(
        db: db,
        directory: directory,
        mode: () => AppMode.serverSync,
      ),
      network: network,
    );
  });
  tearDown(() async {
    await db.close();
    await directory.delete(recursive: true);
  });
  Future<bool> install({
    AppMode mode = AppMode.serverSync,
    bool prefer = true,
  }) => enrollment.checkAndInstall(
    'http://127.0.0.1:3000',
    mode: mode,
    preferCurrentSnapshot: prefer,
    onDownloading: () {},
  );
  test('standalone rejects before health or enrollment', () async {
    await expectLater(install(mode: AppMode.standalone), throwsStateError);
    expect(connections.healthCalls, 0);
    expect(connections.requests, isEmpty);
  });
  test('an empty server keeps its ordinary initialization', () async {
    connections.status['server_mode'] = 'empty';
    connections.status['current_snapshot_available'] = false;
    expect(await install(), isFalse);
    expect(connections.requests, isEmpty);
  });
  test(
    'selected current snapshot never silently falls back on an older server',
    () async {
      connections.status.remove('current_snapshot_available');
      await expectLater(
        install(),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('Actualiza el servidor'),
          ),
        ),
      );
      expect(connections.requests, isEmpty);
      expect(await SyncInstallationFileStore(directory).read(), isNull);
      expect(await install(prefer: false), isFalse);
    },
  );
  test(
    'existing local data keeps ordinary synchronization without requesting a replacement',
    () async {
      await db.customStatement(
        "INSERT INTO espacios(id,nombre,visibilidad) VALUES('existing','Conservar',0)",
      );
      expect(await install(), isFalse);
      expect(connections.requests, isEmpty);
      expect(await db.select(db.espacios).get(), hasLength(1));
    },
  );
  test(
    'current snapshot request honors disabled enrollment and resumes the network',
    () async {
      await expectLater(
        install(),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('deshabilitada'),
          ),
        ),
      );
      expect(connections.requests, [true]);
      expect(await SyncInstallationFileStore(directory).read(), isNull);
      network.beginRequest();
      network.endRequest();
      expect(await db.select(db.events).get(), isEmpty);
    },
  );
  test(
    'deselected option preserves the mandatory imported baseline flow',
    () async {
      connections.status['baseline_bootstrap_required'] = true;
      await expectLater(install(prefer: false), throwsStateError);
      expect(connections.requests, [false]);
    },
  );
}
