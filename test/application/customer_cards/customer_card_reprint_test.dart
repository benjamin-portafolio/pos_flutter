import 'dart:typed_data';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:pdf/pdf.dart';
import 'package:pos_flutter/application/commands/clientes/crear_cliente_command.dart';
import 'package:pos_flutter/application/commands/customer_cards/assign_customer_card_command.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/customer_cards/customer_card_renderer.dart';
import 'package:pos_flutter/application/customer_cards/customer_card_reprint_service.dart';
import 'package:pos_flutter/data/local/customer_cards/customer_card_pdf.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/repositories/drift_customer_card_repository.dart';
import 'package:pos_flutter/domain/customer_cards/customer_card.dart';
import 'package:pos_flutter/domain/customer_cards/customer_card_snapshot.dart';
import '../../support/loyalty_redemption_harness.dart';
import 'customer_cards_test.dart' as fixtures;

class _Renderer implements CustomerCardRenderer {
  List<CustomerCard>? cards;
  CustomerCardSnapshot? snapshot;
  Future<void> Function()? duringRender;

  @override
  Future<Uint8List> render(
    CustomerCardSnapshot snapshot,
    List<CustomerCard> cards, {
    bool example = false,
  }) async {
    this.snapshot = snapshot;
    this.cards = cards;
    await duringRender?.call();
    return CustomerCardPdf().render(snapshot, cards);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final mode in AppMode.values) {
    group(mode.name, () {
      late LoyaltyRedemptionHarness h;
      late DriftCustomerCardRepository repository;
      late _Renderer renderer;
      late CustomerCardReprintService service;
      setUp(() async {
        h = LoyaltyRedemptionHarness(mode: mode);
        await h.prepare();
        repository = DriftCustomerCardRepository(h.cards);
        renderer = _Renderer();
        service = CustomerCardReprintService(
          repository: repository,
          renderer: renderer,
        );
      });
      tearDown(() async {
        await h.db.close();
        await h.config.dispose();
      });

      Future<void> assign(CustomerCard card) => h.loyaltyCommands.assign(
        AssignCustomerCardCommand(code: card.code, clienteId: h.customerId),
      );

      test(
        'solo exporta la tarjeta elegida y conserva puntos, eventos, refs y lote',
        () async {
          final batch = await fixtures
              .service(h)
              .issue(fixtures.issue(count: 3));
          await assign(batch.cards.first);
          await assign(batch.cards.last);
          final other = await h.clients.crearCliente(
            const CrearClienteCommand(nombre: 'Otro'),
          );
          await h.loyaltyCommands.assign(
            AssignCustomerCardCommand(
              code: batch.cards[1].code,
              clienteId: other,
            ),
          );
          await h.earn();
          final balance = await h.loyalty.watchBalance(h.customerId).first;
          final before = await h.db.select(h.db.events).get();
          final refs = await h.db.select(h.db.eventRefs).get();
          final docs = await h.db.select(h.db.customerCardDocuments).get();
          final cards = await repository.watchAssignedCards(h.customerId).first;
          expect(cards.map((c) => c.card.id), [
            batch.cards.first.id,
            batch.cards.last.id,
          ]);
          final result = await service.render(
            clienteId: h.customerId,
            cardId: batch.cards.last.id,
            paper: 'a4',
          );
          expect(result.codes, 1);
          expect(result.pages, 1);
          expect(result.paper, PdfPageFormat.a4);
          expect(String.fromCharCodes(result.bytes.take(5)), '%PDF-');
          expect(renderer.cards!.single.id, batch.cards.last.id);
          expect(renderer.cards!.single.code, batch.cards.last.code);
          expect(renderer.snapshot!.businessName, batch.snapshot.businessName);
          expect(renderer.snapshot!.paper, 'a4');
          expect(
            (await h.cards.batch(batch.id))!.cards.map((c) => c.code),
            batch.cards.map((c) => c.code),
          );
          expect(
            (await h.cards.batch(batch.id))!.snapshot.paper,
            batch.snapshot.paper,
          );
          expect(await h.db.select(h.db.events).get(), before);
          expect(await h.db.select(h.db.eventRefs).get(), refs);
          expect(await h.db.select(h.db.customerCardDocuments).get(), docs);
          expect(
            (await h.loyalty.watchBalance(h.customerId).first).available,
            balance.available,
          );
          expect(
            (await h.loyalty.watchBalance(h.customerId).first).pending,
            balance.pending,
          );
          expect(
            mode == AppMode.standalone ? refs.isEmpty : refs.isNotEmpty,
            isTrue,
          );
          await expectLater(
            service.render(
              clienteId: h.customerId,
              cardId: batch.cards[1].id,
              paper: 'letter',
            ),
            throwsStateError,
          );
        },
      );

      test('conserva el código largo de tarjetas anteriores', () async {
        const legacy = 'TC123456789012345678901234';
        final batch = await fixtures
            .service(h, code: () => legacy)
            .issue(fixtures.issue(count: 1));
        await assign(batch.cards.single);
        await service.render(
          clienteId: h.customerId,
          cardId: batch.cards.single.id,
          paper: 'letter',
        );
        expect(renderer.cards!.single.code, legacy);
      });

      test(
        'el stream detecta conflicto y el servicio rechaza antes de generar',
        () async {
          final batch = await fixtures
              .service(h)
              .issue(fixtures.issue(count: 1));
          await assign(batch.cards.single);
          final invalidation = repository
              .watchAssignedCards(h.customerId)
              .firstWhere((cards) => !cards.single.canReprint);
          final assigned =
              (await repository.watchAssignedCards(h.customerId).first).single;
          await (h.db.update(h.db.events)
                ..where((e) => e.eventId.equals(assigned.assignmentEventId!)))
              .write(const EventsCompanion(deliveryStatus: Value('conflict')));
          expect((await invalidation).single.canReprint, isFalse);
          await expectLater(
            service.render(
              clienteId: h.customerId,
              cardId: assigned.card.id,
              paper: 'letter',
            ),
            throwsStateError,
          );
          expect(renderer.cards, isNull);
        },
      );

      test('rechaza la emisión invalidada durante la generación', () async {
        final batch = await fixtures.service(h).issue(fixtures.issue(count: 1));
        await assign(batch.cards.single);
        renderer.duringRender = () async {
          await (h.db.update(h.db.events)
                ..where((e) => e.eventId.equals(batch.eventId)))
              .write(const EventsCompanion(deliveryStatus: Value('rejected')));
        };
        await expectLater(
          service.render(
            clienteId: h.customerId,
            cardId: batch.cards.single.id,
            paper: 'letter',
          ),
          throwsStateError,
        );
      });
    });
  }
}
