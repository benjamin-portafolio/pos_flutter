import 'dart:io';
import 'package:pos_flutter/application/commands/caja/abrir_caja_command.dart';
import '../../../support/cash_rounding_fixture.dart';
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
      'respaldo, restore y reinicio conservan total original, redondeo y cambio $mode',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'rounding-backup-',
        );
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
          withCash: true,
          database: AppDatabase.forTesting(
            NativeDatabase(await appDatabaseFile()),
          ),
        );
        addTearDown(h.config.dispose);
        await seedAmount(h, 12570);
        h.config.update(h.config.config.copyWith(cashRoundingEnabled: true));
        h.capabilities.values[h.endpoint.baseUrl] = ['cash_rounding_v1'];
        await h.cash.abrir(
          AbrirCajaCommand(sessionId: pricingId(901), openingMinor: 0),
        );
        final draft = (await h.db.saleDao.findById(h.saleId))!;
        await h.sales.confirmar(
          ConfirmarVentaCommand(
            saleId: h.saleId,
            expectedDraftEventId: draft.lastEventId!,
            expectedTotalMinor: draft.totalMinor,
            expectedCashRoundingMinor: 30,
            receivedMinor: 20000,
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
          final payment =
              (await reopened.select(reopened.salePayments).get()).single;
          expect(payment.amountMinor, 12570);
          expect(payment.cashRoundingMinor, 30);
          expect(payment.changeMinor, 7400);
          expect(
            (await reopened.saleDao.findById(h.saleId))!.totalMinor,
            12570,
          );
          expect(
            (await reopened.select(reopened.cashMovements).get())
                .single
                .amountMinor,
            12600,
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
          expect(bank.netMinor, BigInt.zero);
        } finally {
          await reopened.close();
        }
      },
    );
  }
}
