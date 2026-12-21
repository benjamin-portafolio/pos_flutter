import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/native.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/commands/ventas/confirmar_venta_command.dart';
import 'package:pos_flutter/data/local/backup/database_snapshot_service.dart';
import 'package:pos_flutter/data/local/backup/database_state_reader.dart';
import 'package:pos_flutter/data/local/backup/database_restore_service.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/repositories/transfer_summary_repository_impl.dart';
import '../../../support/line_pricing_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final mode in AppMode.values) {
    test(
      'respaldo, restore y reinicio conservan tarjeta y neto $mode',
      () async {
        final directory = await Directory.systemTemp.createTemp('card-backup-');
        addTearDown(() => directory.delete(recursive: true));
        const channel = MethodChannel('plugins.flutter.io/path_provider');
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(channel, (_) async => directory.path);
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(channel, null),
        );
        final h = LinePricingHarness(
          mode,
          database: AppDatabase.forTesting(
            NativeDatabase(await appDatabaseFile()),
          ),
        );
        addTearDown(h.config.dispose);
        await h.catalog();
        await h.seed();
        h.config.update(
          h.config.config.copyWith(
            cardPaymentsEnabled: true,
            cardCommissionBps: 600,
            cardChargeCustomer: true,
          ),
        );
        h.capabilities.values[h.endpoint.baseUrl] = ['card_payments_v1'];
        final draft = (await h.db.saleDao.findById(h.saleId))!;
        await h.sales.confirmar(
          ConfirmarVentaCommand(
            saleId: h.saleId,
            expectedDraftEventId: draft.lastEventId!,
            expectedTotalMinor: draft.totalMinor,
            paymentMethod: 'card',
            cardCommissionBps: 600,
            cardChargeCustomer: true,
          ),
        );
        final before = (await h.db.select(h.db.salePayments).get()).single;
        final backup = await DriftDatabaseSnapshotService(
          db: h.db,
          stateReader: DriftDatabaseStateReader(db: h.db),
        ).createSnapshot();
        addTearDown(() => backup.file.parent.delete(recursive: true));
        await DriftDatabaseRestoreService(
          db: h.db,
        ).restoreSnapshot(backup.file, sha256: backup.sha256);
        final reopened = AppDatabase();
        try {
          expect(
            (await reopened.select(reopened.salePayments).get()).single,
            before,
          );
          final bank =
              await TransferSummaryRepositoryImpl(
                    reopened,
                    includeCardNet: true,
                  )
                  .watchTransferSummary(
                    fromMs: 0,
                    toMs: DateTime.now().millisecondsSinceEpoch + 10000,
                  )
                  .first;
          expect(bank.netMinor, BigInt.from(draft.totalMinor));
        } finally {
          await reopened.close();
        }
      },
    );
  }
}
