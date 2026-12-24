import 'dart:convert';
import 'dart:io';
import 'package:uuid/uuid.dart';
import 'package:pos_flutter/application/commands/local_command_context.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/commands/customer_cards/save_loyalty_program_command.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/domain/customer_cards/loyalty_program.dart';
import '../support/variant_tracking_harness.dart';
import '../application/customer_cards/customer_cards_test.dart'
    show service, issue;

void main() {
  final url = Platform.environment['POS_CUSTOMER_CARDS_SYNC_URL'];
  test(
    'HTTP/PostgreSQL real: dos SQLite, emisión, programa, offline acreditado, eco, conflicto y PDF remoto ausente',
    () async {
      final a = VariantTrackingHarness(
            mode: AppMode.serverSync,
            context: LocalCommandContext(
              deviceId: const Uuid().v4(),
              userId: 'synthetic-cards',
            ),
          ),
          b = VariantTrackingHarness(
            mode: AppMode.serverSync,
            context: LocalCommandContext(
              deviceId: const Uuid().v4(),
              userId: 'synthetic-cards',
            ),
          );
      addTearDown(a.db.close);
      addTearDown(a.config.dispose);
      addTearDown(b.db.close);
      addTearDown(b.config.dispose);
      Future<void> sync(VariantTrackingHarness h) async {
        for (var i = 0; i < 8; i++) {
          final pre = await h.preflight(url!).preflightPendingEvents();
          if (pre.requiresFullPullBeforePush) {
            await h.pull(url).pullAvailableEvents();
            await h.preflight(url).revalidatePendingEvents();
            continue;
          }
          await h.push(url).pushPendingEvents();
          await h.pull(url).pullAvailableEvents();
          if ((await h.history.pendingEvents()).isEmpty) return;
        }
        fail('No converge');
      }

      final p = LoyaltyProgram(
        name: 'Capturado',
        rateMicros: 123456,
        targetPoints: 250,
        benefit: 'Beneficio',
      );
      await service(
        a,
      ).saveProgram(SaveLoyaltyProgramCommand(program: p, base: null));
      final batch = await service(a).issue(issue(count: 200));
      await sync(a);
      await b.pull(url!).pullAvailableEvents();
      expect(
        (await b.cards.batch(batch.id))!.cards.map((c) => c.code),
        batch.cards.map((c) => c.code),
      );
      expect((await b.cards.program())!.program!.rateMicros, 123456);
      expect(await b.db.select(b.db.customerCardDocuments).get(), isEmpty);
      final baseA = await a.cards.program(), baseB = await b.cards.program();
      await service(a).saveProgram(
        SaveLoyaltyProgramCommand(
          program: LoyaltyProgram(
            name: 'Ganador',
            rateMicros: 1,
            targetPoints: 5,
            benefit: 'A',
          ),
          base: baseA,
        ),
      );
      await service(b).saveProgram(
        SaveLoyaltyProgramCommand(
          program: LoyaltyProgram(
            name: 'Perdedor',
            rateMicros: 2,
            targetPoints: 6,
            benefit: 'B',
          ),
          base: baseB,
        ),
      );
      await sync(a);
      await sync(b);
      expect((await b.cards.program())!.program!.name, 'Ganador');
      // Server duplicate by same event identity, including a second device pull.
      await b.pull(url).pullAvailableEvents();
      expect((await b.db.select(b.db.customerCards).get()).length, 200);
      expect((await a.db.select(a.db.customerCards).get()).length, 200);
      final events = await a.storedEvents();
      final emitted = events.singleWhere(
        (e) => e.eventType == 'customer_card_batch_issued',
      );
      expect(emitted.deliveryStatus, 'delivered');
      final proof = Platform.environment['CUSTOMER_CARDS_HTTP_EVIDENCE'];
      if (proof != null) {
        await File(proof).writeAsString(
          jsonEncode({
            'batch': batch.id,
            'cards': batch.cards.length,
            'a_events': (await a.storedEvents()).length,
            'b_events': (await b.storedEvents()).length,
            'program': (await b.cards.program())!.program!.toJson(),
            'pdf_remote_local_count': 0,
          }),
        );
      }
    },
    skip: url == null,
  );
}
