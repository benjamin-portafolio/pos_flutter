import 'dart:convert';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/recovery/baseline_bootstrap_service.dart';
import 'package:pos_flutter/application/recovery/recovery_attempt_store.dart';
import 'package:pos_flutter/application/recovery/recovery_cancellation.dart';
import 'package:pos_flutter/application/recovery/recovery_diagnostic.dart';
import 'package:pos_flutter/application/recovery/recovery_package_reader.dart';
import 'package:pos_flutter/application/recovery/recovery_package_service.dart';
import 'package:pos_flutter/application/recovery/recovery_transfer_service.dart';
import 'package:pos_flutter/data/local/backup/database_snapshot_service.dart';
import 'package:pos_flutter/data/local/backup/database_restore_service.dart';
import 'package:pos_flutter/data/local/backup/database_state_reader.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/recovery/drift_recovery_snapshot_source.dart';
import 'package:pos_flutter/data/local/recovery/http_baseline_bootstrap_transport.dart';
import 'package:pos_flutter/data/local/recovery/http_recovery_transport.dart';
import 'package:pos_flutter/data/local/recovery/sqlite_baseline_bootstrap_installer.dart';
import '../support/line_pricing_s5_terminal.dart';

const _tables = [
  'sales',
  'sale_items',
  'events',
  'event_refs',
  'sale_payments',
  'credit_sales',
  'sale_adjustments',
  'sale_adjustment_lines',
  'sale_credit_reductions',
  'inventory_balances',
  'inventory_movements',
  'cash_sessions',
  'cash_movements',
  'loyalty_movements',
];
Future<Map<String, Object?>> _rows(AppDatabase db) async => {
  for (final table in _tables)
    table: (await db.customSelect('SELECT * FROM $table ORDER BY 1').get())
        .map((r) => r.data)
        .toList(),
};

void main() {
  final oldWarnings = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);
  tearDownAll(
    () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = oldWarnings,
  );
  TestWidgetsFlutterBinding.ensureInitialized();
  final input = Platform.environment['POS_LINE_S5_HTTP'];
  test(
    'S5 real HTTP current bootstrap, backup/restore with pending, device export and complete server recovery',
    () async {
      final old = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = old);
      final info = jsonDecode(File(input!).readAsStringSync()) as Map;
      expect(info['database'], 'pos_nest_test_line_s5');
      final url = info['url'] as String, bridge = info['bridge'] as String;
      final root = Directory(
        '${File(input).parent.path}/recovery-${const Uuid().v4()}',
      )..createSync();
      Future<Map<String, dynamic>> post(String path, [Object? body]) async {
        final r = await http.post(
          Uri.parse('$bridge$path'),
          headers: {'Content-Type': 'application/json'},
          body: body == null ? null : jsonEncode(body),
        );
        expect(r.statusCode, 200, reason: r.body);
        return jsonDecode(r.body) as Map<String, dynamic>;
      }

      Future<Map<String, dynamic>> server() async =>
          jsonDecode((await http.get(Uri.parse('$bridge/evidence'))).body)
              as Map<String, dynamic>;
      Future<AppDatabase> bootstrap(
        Map grant,
        String folder, {
        bool current = false,
      }) async {
        final transport = HttpBaselineBootstrapTransport(
          baseUri: Uri.parse(url),
          serverInstanceId:
              (grant['server'] ?? grant['server_instance_id']) as String,
          generationId:
              (grant['generation'] ?? grant['generation_id']) as String,
          enrollmentToken: grant['token'] as String,
        );
        try {
          final installed = await BaselineBootstrapService().installEmpty(
            mode: AppMode.serverSync,
            expectedServer:
                (grant['server'] ?? grant['server_instance_id']) as String,
            expectedGeneration:
                (grant['generation'] ?? grant['generation_id']) as String,
            expectedDigest: grant['bootstrap_digest'] as String,
            transport: transport,
            installer: SqliteBaselineBootstrapInstaller(
              Directory('${root.path}/$folder'),
            ),
          );
          return AppDatabase.forTesting(
            NativeDatabase(File(installed['database_path'] as String)),
          );
        } finally {
          transport.close();
        }
      }

      final before = await server();
      final currentGrant = await post('/bootstrap/current');
      var source = await bootstrap(currentGrant, 'source', current: true);
      try {
        final original = await _rows(source);
        expect(
          (original['sale_items'] as List).where(
            (r) => r['price_selection'] == 'manual',
          ),
          isNotEmpty,
        );
        expect(
          await source.customSelect('PRAGMA foreign_key_check').get(),
          isEmpty,
        );
        expect(
          (await server())['sales'],
          before['sales'],
        ); // bootstrap never replays effects.
        // Create a pending event in a disposable backup clone, preserving the clean source.
        final snapshot = await DriftDatabaseSnapshotService(
          db: source,
          stateReader: DriftDatabaseStateReader(db: source),
        ).createSnapshot();
        final cloneRoot = Directory('${root.path}/backup-source')..createSync();
        await snapshot.file.copy('${cloneRoot.path}/backup-device.sqlite');
        final clone = LinePricingS5Terminal(cloneRoot, 'backup-device', url);
        await clone.create(tracked: false, name: 'Pending S5 retained');
        expect(await clone.history.pendingEvents(), hasLength(1));
        final pendingRows = await _rows(clone.db);
        final pendingSnapshot = await DriftDatabaseSnapshotService(
          db: clone.db,
          stateReader: DriftDatabaseStateReader(db: clone.db),
        ).createSnapshot();
        await clone.dispose();
        final restoreRoot = Directory('${root.path}/restore')..createSync();
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              (_) async => restoreRoot.path,
            );
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(
                const MethodChannel('plugins.flutter.io/path_provider'),
                null,
              ),
        );
        final destination = AppDatabase();
        await destination.customSelect('SELECT 1').get();
        await DriftDatabaseRestoreService(
          db: destination,
        ).restoreSnapshot(pendingSnapshot.file, sha256: pendingSnapshot.sha256);
        for (var i = 0; i < 2; i++) {
          final restored = AppDatabase();
          try {
            expect(await _rows(restored), pendingRows);
            expect(
              await restored.customSelect('PRAGMA foreign_key_check').get(),
              isEmpty,
            );
          } finally {
            await restored.close();
          }
        }
        // Generate the complete package using the real device exporter, not JSON reduced by a test.
        final cancellation = RecoveryCancellation();
        final captured = await DriftRecoverySnapshotSource(source).capture(
          privateDirectory: root,
          mode: AppMode.serverSync,
          deviceId: 's5-bootstrap-source',
          appRevision: 'b501c889+S1-S5-dirty-test',
          cancellation: cancellation,
        );
        late Directory package;
        late String digest;
        Map<String, Object?> diagnostic;
        try {
          final result = await RecoveryDiagnostic.inspect(
            captured,
            cancellation,
          );
          diagnostic = result.toJson();
          File(
            '${File(input).parent.parent.path}/recovery-diagnostic.json',
          ).writeAsStringSync(
            const JsonEncoder.withIndent('  ').convert(diagnostic),
          );
          expect(result.admissible, isTrue, reason: jsonEncode(diagnostic));
          package = await RecoveryPackageService().generate(
            captured,
            privateDirectory: root,
            cancellation: cancellation,
          );
          digest = await RecoveryPackageReader().verify(package, cancellation);
        } finally {
          captured.close();
        }
        final manifest =
            jsonDecode(File('${package.path}/manifest.json').readAsStringSync())
                as Map;
        final grant = await post('/recovery/prepare', {
          'package_id': manifest['package_id'],
          'manifest_digest': digest,
          'source_device_id': (manifest['source'] as Map)['device_id'],
        });
        final transport = HttpRecoveryTransport(
          mode: AppMode.serverSync,
          destination: Uri.parse(url),
          server: grant['server'] as String,
          generation: grant['generation'] as String,
          token: grant['token'] as String,
        );
        final store = RecoveryAttemptStore(Directory('${root.path}/attempt'));
        final service = RecoveryTransferService(
          store,
          pollInterval: const Duration(milliseconds: 20),
        );
        late Map<String, Object?> published;
        try {
          await service.begin(
            mode: AppMode.serverSync,
            package: package,
            destination: Uri.parse(url),
            server: grant['server'] as String,
            generation: grant['generation'] as String,
            token: grant['token'] as String,
          );
          final checked = await service.run(
            transport,
            cancellation: RecoveryCancellation(),
          );
          expect(
            checked['state'],
            'ready_to_commit',
            reason: jsonEncode(checked),
          );
          expect((await server())['sales'], isEmpty);
          published = await service.run(
            transport,
            cancellation: RecoveryCancellation(),
            publish: true,
          );
          expect(
            published['state'],
            'completed',
            reason: jsonEncode(published),
          );
          final repeated = await RecoveryTransferService(
            store,
          ).run(transport, cancellation: RecoveryCancellation(), publish: true);
          final receipt = (published['progress'] as Map)['receipt'];
          expect(receipt, isA<Map>());
          expect((repeated['progress'] as Map)['receipt'], receipt);
        } finally {
          transport.close();
        }
        final recovered = await server();
        // Logical recovery may restamp projection versions/provenance; business JSON is exact.
        for (final table in [
          'sales',
          'sale_items',
          'sale_payments',
          'credit_sales',
          'sale_adjustments',
          'sale_credit_reductions',
          'inventory_balances',
          'inventory_movements',
          'cash_sessions',
          'cash_movements',
          'loyalty_movements',
        ]) {
          expect(
            (recovered[table] as List).length,
            (before[table] as List).length,
            reason: table,
          );
        }
        final oldLines = {
          for (final r in before['sale_items'] as List) r['sale_item_id']: r,
        };
        for (final r in recovered['sale_items'] as List) {
          expect(r['snapshot'], oldLines[r['sale_item_id']]['snapshot']);
          expect(r['total_minor'], oldLines[r['sale_item_id']]['total_minor']);
        }
        for (final table in [
          'sales',
          'sale_payments',
          'credit_sales',
          'inventory_balances',
          'cash_movements',
          'loyalty_movements',
        ]) {
          final oldRows = before[table] as List,
              newRows = recovered[table] as List;
          for (var i = 0; i < oldRows.length; i++) {
            for (final key in [
              'total_minor',
              'pricing_contract_version',
              'pricing_mode',
              'amount_minor',
              'quantity_on_hand_atomic',
              'quantity_available_atomic',
              'points_atoms',
            ]) {
              if (oldRows[i].containsKey(key)) {
                expect(newRows[i][key], oldRows[i][key], reason: '$table/$key');
              }
            }
          }
        }
        final recoveredGrant = await post('/bootstrap/recovered');
        final empty = await bootstrap(recoveredGrant, 'empty-after-recovery');
        try {
          final finalRows = await _rows(empty);
          final originalLines = original['sale_items'] as List,
              finalLines = finalRows['sale_items'] as List;
          expect(finalLines.length, originalLines.length);
          for (var i = 0; i < originalLines.length; i++) {
            for (final key in [
              'price_selection',
              'manual_price_metadata_json',
              'consumption_configuration_key_present',
              'unit_price_minor',
              'standard_cost_minor_snapshot',
              'measured_quantity_atomic',
            ]) {
              expect(finalLines[i][key], originalLines[i][key], reason: key);
            }
          }
          expect(
            await empty.customSelect('PRAGMA foreign_key_check').get(),
            isEmpty,
          );
        } finally {
          await empty.close();
        }
        File(
          '${File(input).parent.parent.path}/recovery-http.json',
        ).writeAsStringSync(
          const JsonEncoder.withIndent('  ').convert({
            'package_digest': digest,
            'package_path': package.path,
            'snapshot_hash': snapshot.sha256,
            'pending_snapshot_hash': pendingSnapshot.sha256,
            'restore_equal_on_two_opens': true,
            'diagnostic': diagnostic,
            'receipt': (published['progress'] as Map)['receipt'],
            'before': before,
            'after': recovered,
          }),
        );
        await snapshot.file.parent.delete(recursive: true);
        await pendingSnapshot.file.parent.delete(recursive: true);
      } finally {
        await source.close();
      }
    },
    skip: input == null
        ? 'Requires dedicated S5 PostgreSQL/HTTP harness'
        : false,
    timeout: const Timeout(Duration(minutes: 6)),
  );
}
