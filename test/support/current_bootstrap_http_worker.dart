import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:pos_flutter/application/commands/local_command_context.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/sync/sync_endpoint_config.dart';
import 'package:pos_flutter/application/sync/sync_installation.dart';
import 'package:pos_flutter/application/sync/sync_network_gate.dart';
import 'package:pos_flutter/application/sync/sync_pull_service.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/recovery/drift_empty_device_enrollment.dart';
import 'package:pos_flutter/data/local/recovery/drift_recovery_source_binder.dart';
import 'package:pos_flutter/data/local/recovery/http_connection_attempts.dart';
import 'package:pos_flutter/data/local/recovery/sync_installation_file_store.dart';
import 'package:pos_flutter/data/local/sync/guarded_sync_client.dart';

import 'variant_tracking_harness.dart';

void main() {
  final endpoint = Platform.environment['POS_CURRENT_BOOTSTRAP_URL'];
  test(
    'current snapshot preserves commercial projections and pulls only changes after the cut',
    () async {
      final uri = Uri.parse(endpoint!);
      expect(uri.host, '127.0.0.1');
      final directory = await Directory.systemTemp.createTemp(
        'pos-current-bootstrap-',
      );
      final file = File('${directory.path}/operative.sqlite');
      var db = AppDatabase.forTesting(NativeDatabase(file));
      final store = SyncInstallationFileStore(directory);
      final progress = <(int, int)>[];
      final network = SyncNetworkGate(isServerSync: () => true);
      try {
        final enrollment = DriftEmptyDeviceEnrollment(
          connections: HttpConnectionAttempts(
            Directory('${directory.path}/attempts'),
          ),
          binder: DriftRecoverySourceBinder(
            db: db,
            directory: directory,
            mode: () => AppMode.serverSync,
          ),
          network: network,
        );
        expect(
          await enrollment.checkAndInstall(
            endpoint,
            mode: AppMode.serverSync,
            preferCurrentSnapshot: true,
            onDownloading: () {},
            onProgress: (received, total) => progress.add((received, total)),
          ),
          isTrue,
        );
        expect(progress, isNotEmpty);
        expect(progress.last.$1, progress.last.$2);
        final saved = (await store.read())!;
        final binding = saved['binding'] as Map;
        final cut = int.parse(binding['baseline_high_watermark'] as String);
        final device = binding['device_id'] as String;
        expect(device, isNot('recovery-fixture-source-A'));
        final suppliers = int.parse(
          Platform.environment['POS_CURRENT_EXPECTED_SUPPLIERS']!,
        );
        expect(await db.select(db.suppliers).get(), hasLength(suppliers));
        expect(
          await db.syncCheckpointDao.obtenerLastFullPullServerSequence(),
          cut,
        );
        expect(
          (await db
                  .customSelect(
                    "SELECT count(*) AS n FROM events WHERE delivery_status!='delivered' OR application_status!='applied'",
                  )
                  .getSingle())
              .read<int>('n'),
          0,
        );
        expect(
          (await db.customSelect('SELECT count(*) AS n FROM sales').getSingle())
              .read<int>('n'),
          greaterThan(0),
        );
        expect(
          await db.customSelect('PRAGMA foreign_key_check').get(),
          isEmpty,
        );
        await db.close();
        db = AppDatabase.forTesting(NativeDatabase(file));
        final harness = VariantTrackingHarness(
          database: db,
          mode: AppMode.serverSync,
          context: LocalCommandContext(
            deviceId: device,
            userId: 'new-installation',
          ),
          isolatedSyncHarness: true,
        );
        final installation = SyncInstallation(saved, persist: store.write);
        final client = GuardedSyncClient(
          SyncNetworkGate(isServerSync: () => true),
          http.Client(),
          installation: installation,
        );
        try {
          expect(
            installation.allows(Uri.parse('$endpoint/sync/push')),
            isFalse,
          );
          final report = await SyncPullService(
            syncPersistence: harness.history,
            remoteEventApplier: harness.remote,
            endpointConfig: SyncEndpointConfig(initialBaseUrl: endpoint),
            commandContext: harness.context,
            client: client,
          ).pullAvailableEvents();
          expect(report.total, 1);
          expect(report.lastCursor, greaterThan(cut));
          expect(await db.select(db.suppliers).get(), hasLength(suppliers + 1));
          await installation.activate();
          expect(installation.allows(Uri.parse('$endpoint/sync/push')), isTrue);
        } finally {
          client.close();
        }
        await db.close();
        db = AppDatabase.forTesting(NativeDatabase(file));
        expect(await db.select(db.suppliers).get(), hasLength(suppliers + 1));
        expect(((await store.read())!['binding'] as Map)['device_id'], device);
        expect(
          await db.customSelect('PRAGMA foreign_key_check').get(),
          isEmpty,
        );
      } finally {
        await db.close();
        await directory.delete(recursive: true);
      }
    },
    skip: endpoint == null,
    timeout: const Timeout(Duration(minutes: 3)),
  );
}
