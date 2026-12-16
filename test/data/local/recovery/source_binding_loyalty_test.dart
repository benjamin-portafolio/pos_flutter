import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/commands/customer_cards/assign_customer_card_command.dart';
import 'package:pos_flutter/application/commands/customer_cards/select_sale_customer_command.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/drift/drift_customer_card_store.dart';
import 'package:pos_flutter/data/local/drift/drift_customer_loyalty_store.dart';
import 'package:pos_flutter/data/local/recovery/drift_recovery_source_binder.dart';
import 'package:pos_flutter/data/local/recovery/recovery_content_comparer.dart';
import 'package:sqlite3/sqlite3.dart' as sqlite;
import 'package:uuid/uuid.dart';

import '../../../application/customer_cards/customer_cards_test.dart' as cards;
import '../../../support/loyalty_redemption_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'source comparison includes ownership and loyalty movement values',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'loyalty-compare-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final original = File('${directory.path}/original.sqlite');
      final h = LoyaltyRedemptionHarness(
        database: AppDatabase.forTesting(NativeDatabase(original)),
      );
      await h.prepare();
      final batch = await cards.service(h).issue(cards.issue(count: 1));
      await h.loyaltyCommands.assign(
        AssignCustomerCardCommand(
          code: batch.cards.single.code,
          clienteId: h.customerId,
        ),
      );
      await h.earn();
      await h.db.close();
      await h.config.dispose();
      final current = await original.copy('${directory.path}/current.sqlite');
      expect(RecoveryContentComparer.matches(original, current), isTrue);
      for (final sql in [
        'UPDATE customer_card_assignments SET active=0',
        "UPDATE loyalty_movements SET state='card_conflict'",
      ]) {
        await original.copy(current.path);
        final connection = sqlite.sqlite3.open(current.path);
        try {
          final revision = connection
              .select('SELECT data_revision FROM recovery_local_state')
              .single['data_revision'];
          connection.execute(sql);
          // Equal counters cannot replace comparing the persisted business values.
          connection.execute(
            'UPDATE recovery_local_state SET data_revision=?',
            [revision],
          );
        } finally {
        connection.close();
        }
        expect(RecoveryContentComparer.matches(original, current), isFalse);
      }
    },
  );
  for (final failCopy in [false, true]) {
    test(
      'bootstrap preserves card, points and redemption; rollback=$failCopy',
      () async {
        final directory = await Directory.systemTemp.createTemp(
          'binding-loyalty-',
        );
        addTearDown(() => directory.delete(recursive: true));
        final staged = File('${directory.path}/baseline.sqlite');
        final h = LoyaltyRedemptionHarness(
          mode: AppMode.serverSync,
          database: AppDatabase.forTesting(NativeDatabase(staged)),
        );
        await h.prepare();
        final batch = await cards
            .service(h, caps: h.capabilities)
            .issue(cards.issue(count: 1));
        await h.loyaltyCommands.assign(
          AssignCustomerCardCommand(
            code: batch.cards.single.code,
            clienteId: h.customerId,
          ),
        );
        final card = (await h.loyalty.card(batch.cards.single.code))!;
        await h.loyaltyCommands.select(
          SelectSaleCustomerCommand(
            saleId: const Uuid().v4(),
            expectedEventId: null,
            clienteId: h.customerId,
            cardId: card.cardId,
            assignmentEventId: card.assignmentEventId,
          ),
        );
        await h.earn();
        final intent = await h.intent();
        await h.loyaltyCommands.redeem(intent);
        await h.db.customStatement(
          "UPDATE events SET delivery_status='delivered',server_sequence=local_sequence",
        );
        final assignments = await h.db
            .select(h.db.customerCardAssignments)
            .get();
        final movements = await h.db.select(h.db.loyaltyMovements).get();
        final redemption = await h.db.eventDao.obtenerEventoPorId(intent.id);
        expect(
          (await h.loyalty.watchBalance(h.customerId).first).availableText,
          '1',
        );
        await h.db.close();
        await h.config.dispose();

        final local = File('${directory.path}/local.sqlite');
        var db = AppDatabase.forTesting(NativeDatabase(local));
        final binder = DriftRecoverySourceBinder(
          db: db,
          directory: Directory('${directory.path}/installation'),
          mode: () => AppMode.serverSync,
          afterCopyForTesting: failCopy
              ? () async => throw StateError('interrupted')
              : null,
        );
        final install = binder.installEmpty(
          endpoint: 'http://127.0.0.1:3000',
          staged: {
            'database_path': staged.path,
            'binding': {
              'server_instance_id': const Uuid().v4(),
              'generation_id': const Uuid().v4(),
              'device_id': const Uuid().v4(),
              'dataset_id': const Uuid().v4(),
              'token': 'a' * 64,
            },
          },
        );
        if (failCopy) {
          await expectLater(install, throwsStateError);
          expect(await db.select(db.events).get(), isEmpty);
          expect(await db.select(db.customerCardAssignments).get(), isEmpty);
          expect(await db.select(db.loyaltyMovements).get(), isEmpty);
        } else {
          await install;
        }
        await db.close();
        if (failCopy) return;
        db = AppDatabase.forTesting(NativeDatabase(local));
        addTearDown(() => db.close());
        expect(await db.select(db.customerCardAssignments).get(), assignments);
        expect(await db.select(db.loyaltyMovements).get(), movements);
        expect(await db.eventDao.obtenerEventoPorId(intent.id), redemption);
        final loyalty = DriftCustomerLoyaltyStore(db);
        expect(
          await DriftCustomerCardStore(
            db,
          ).watchAssignedCards(h.customerId).first,
          hasLength(1),
        );
        await loyalty.rebuild();
        expect(
          (await loyalty.watchBalance(h.customerId).first).availableText,
          '1',
        );
        expect(
          (await loyalty.watchMovements(h.customerId).first).where(
            (m) => m['kind'] == 'redeem',
          ),
          hasLength(1),
        );
        expect(
          await db.customSelect('PRAGMA foreign_key_check').get(),
          isEmpty,
        );
      },
    );
  }
}
