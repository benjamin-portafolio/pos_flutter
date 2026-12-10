import 'package:pos_flutter/data/local/drift/offer_pricing_schema.dart';
import 'dart:io';
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/recovery/recovery_cancellation.dart';
import 'package:pos_flutter/application/recovery/recovery_customer_loyalty_validator.dart';
import 'package:pos_flutter/application/recovery/recovery_event_contract.dart';
import 'package:pos_flutter/application/sync/payloads/loyalty_points_redeemed_payload.dart';
import 'package:pos_flutter/application/sync/revalidation/loyalty_redemption_pending_validator.dart';
import 'package:pos_flutter/application/sync/sync_event_dependencies.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/recovery/drift_recovery_snapshot_source.dart';
import '../../support/loyalty_redemption_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final mode in AppMode.values) {
    test(
      '${mode.name}: acumula, canjea una meta, conserva sobrante, reintenta y recupera historial',
      () async {
        final h = LoyaltyRedemptionHarness(mode: mode);
        addTearDown(h.db.close);
        addTearDown(h.config.dispose);
        await h.prepare();
        await h.earn();
        await h.earn();
        expect(
          (await h.loyalty.watchBalance(h.customerId).first).availableText,
          '8',
        );
        final intent = await h.intent();
        await h.loyaltyCommands.redeem(intent);
        await h.loyaltyCommands.redeem(intent);
        final event = (await h.loyalty.redemptionEvent(intent.id))!;
        await h.processor.apply(event);
        await h.loyalty.rebuild();
        expect(
          (await h.loyalty.watchBalance(h.customerId).first).availableText,
          '5',
        );
        final rows = await h.loyalty.watchMovements(h.customerId).first;
        final redeemed = rows.singleWhere((r) => r['kind'] == 'redeem');
        expect(redeemed['points_atoms'], '-300000000');
        expect(redeemed['benefit'], 'Café de regalo');
        expect(
          event.deliveryStatus,
          mode == AppMode.standalone ? 'not_required' : 'pending',
        );
        expect(
          SyncEventDependencies.of(event),
          containsAll(
            LoyaltyPointsRedeemedPayload.fromJson(event.payload).dependencies,
          ),
        );
        expect(
          RecoveryEventContract.dependencies(event.eventType, event.payload),
          isNotEmpty,
        );
        await h.loyaltyCommands.redeem(await h.intent());
        expect(
          (await h.loyalty.watchBalance(h.customerId).first).availableText,
          '2',
        );
        await h.earn();
        expect(
          (await h.loyalty.watchBalance(h.customerId).first).availableText,
          '6',
        );
        await h.program(9);
        expect(
          (await h.loyalty.watchBalance(h.customerId).first).availableText,
          '6',
        );
        final dir = await Directory.systemTemp.createTemp('canje-recovery-');
        addTearDown(() => dir.delete(recursive: true));
        final snapshot = await DriftRecoverySnapshotSource(h.db).capture(
          privateDirectory: dir,
          mode: mode,
          deviceId: h.context.deviceId,
          appRevision: 'canje',
          cancellation: RecoveryCancellation(),
        );
        RecoveryCustomerLoyaltyValidator.validate(snapshot);
        snapshot.close();
        if (mode == AppMode.standalone) {
          expect(await h.db.select(h.db.eventRefs).get(), isEmpty);
          expect(h.capabilities.reads, 0);
        } else {
          final refs = await (h.db.select(h.db.eventRefs)).get();
          expect(refs.where((r) => r.eventId == intent.id).length, 3);
          await h.history.updateEventSyncStatus(
            intent.id,
            'conflict',
            rejectionReason: 'Otro dispositivo canjeó primero',
          );
          expect(
            (await h.loyalty.watchBalance(h.customerId).first).availableText,
            '9',
          );
          expect(
            (await h.loyalty.watchMovements(h.customerId).first).singleWhere(
              (r) => r['id'] == intent.id,
            )['state'],
            'redemption_conflict',
          );
          final dependent = (await h.history.pendingEvents()).firstWhere(
            (e) => e.eventType == LoyaltyPointsRedeemedPayload.eventType,
          );
          expect(
            await LoyaltyRedemptionPendingValidator(
              h.history,
            ).validate(dependent, {}),
            isNotNull,
          );
        }
      },
    );
  }
  test(
    'saldo insuficiente, puntos a crédito, programa obsoleto y servidor incompatible no guardan canjes',
    () async {
      final h = LoyaltyRedemptionHarness();
      addTearDown(h.db.close);
      addTearDown(h.config.dispose);
      await h.prepare();
      await h.earn(credit: true);
      expect(
        (await h.loyalty.watchBalance(h.customerId).first).pendingText,
        '4',
      );
      await expectLater(
        h.loyaltyCommands.redeem(await h.intent()),
        throwsStateError,
      );
      await h.earn();
      final stale = await h.intent();
      await h.program(2);
      await expectLater(h.loyaltyCommands.redeem(stale), throwsStateError);
      expect(
        (await h.loyalty.watchMovements(h.customerId).first).where(
          (r) => r['kind'] == 'redeem',
        ),
        isEmpty,
      );
      final remote = LoyaltyRedemptionHarness(mode: AppMode.serverSync);
      addTearDown(remote.db.close);
      addTearDown(remote.config.dispose);
      await remote.prepare();
      await remote.earn();
      remote.capabilities.value = ['customer_cards_v1', 'customer_loyalty_v1'];
      await expectLater(
        remote.loyaltyCommands.redeem(await remote.intent()),
        throwsStateError,
      );
      expect(
        (await remote.loyalty.watchBalance(remote.customerId).first)
            .availableText,
        '4',
      );
    },
  );
  test(
    'dos confirmaciones concurrentes no gastan el mismo saldo local',
    () async {
      final h = LoyaltyRedemptionHarness();
      addTearDown(h.db.close);
      addTearDown(h.config.dispose);
      await h.prepare();
      await h.earn();
      final a = await h.intent(), b = await h.intent();
      final results = await Future.wait(
        [a, b].map((c) async {
          try {
            await h.loyaltyCommands.redeem(c);
            return true;
          } on StateError {
            return false;
          }
        }),
      );
      expect(results.where((r) => r), hasLength(1));
      expect(
        (await h.loyalty.watchBalance(h.customerId).first).availableText,
        '1',
      );
    },
  );
  test(
    'saldo e historial de canje sobreviven al cierre y reapertura de SQLite',
    () async {
      final dir = await Directory.systemTemp.createTemp('canje-reopen-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/db');
      final h = LoyaltyRedemptionHarness(
        database: AppDatabase.forTesting(NativeDatabase(file)),
      );
      await h.prepare();
      await h.earn();
      await h.loyaltyCommands.redeem(await h.intent());
      final id = h.customerId;
      await h.db.close();
      await h.config.dispose();
      await prepareAppDatabase(file);
      final next = LoyaltyRedemptionHarness(
        database: AppDatabase.forTesting(NativeDatabase(file)),
      );
      addTearDown(next.db.close);
      addTearDown(next.config.dispose);
      expect((await next.loyalty.watchBalance(id).first).availableText, '1');
      await next.loyalty.rebuild();
      expect(
        (await next.loyalty.watchMovements(id).first).where(
          (r) => r['kind'] == 'redeem',
        ),
        hasLength(1),
      );
    },
  );
}
