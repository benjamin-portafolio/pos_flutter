import 'package:drift/drift.dart' show DatabaseConnection;
import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/commands/customer_cards/assign_customer_card_command.dart';
import 'package:pos_flutter/application/commands/customer_cards/customer_loyalty_command_service.dart';
import 'package:pos_flutter/application/commands/customer_cards/select_sale_customer_command.dart';
import 'package:pos_flutter/application/commands/ventas/agregar_producto_borrador_command.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/sync/projections/customer_card_store.dart';
import 'package:pos_flutter/application/sync/projections/customer_loyalty_store.dart';
import 'package:pos_flutter/core/di/injection.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/repositories/cliente_repository_impl.dart';
import 'package:pos_flutter/data/repositories/producto_repository_impl.dart';
import 'package:pos_flutter/data/repositories/sale_draft_repository_impl.dart';
import 'package:pos_flutter/domain/repositories/cliente_repository.dart';
import 'package:pos_flutter/presentation/pages/caja/caja_screen.dart';
import 'package:pos_flutter/presentation/pages/caja/models/sale_draft_display.dart';
import 'package:pos_flutter/presentation/pages/gestion_clientes/customer_cards/customer_loyalty_panel.dart';
import 'package:uuid/uuid.dart';

import '../../../application/customer_cards/customer_cards_test.dart' as cards;
import '../../../support/loyalty_redemption_harness.dart';

void main() {
  for (final mode in AppMode.values) {
    group(mode.name, () {
      late LoyaltyRedemptionHarness h;
      late SaleDraftRepositoryImpl repository;
      late String code;

      setUp(() async {
        h = LoyaltyRedemptionHarness(
          mode: mode,
          database: AppDatabase.forTesting(
            DatabaseConnection(
              NativeDatabase.memory(),
              closeStreamsSynchronously: true,
            ),
          ),
        );
        await h.prepare();
        final batch = await cards
            .service(h, caps: h.capabilities)
            .issue(cards.issue(count: 1));
        code = batch.cards.single.code;
        await h.loyaltyCommands.assign(
          AssignCustomerCardCommand(code: code, clienteId: h.customerId),
        );
        await h.drafts.agregar(
          AgregarProductoBorradorCommand(variantId: h.variantId),
        );
        repository = SaleDraftRepositoryImpl(
          saleDao: h.db.saleDao,
          userId: h.context.userId,
          deviceId: h.context.deviceId,
        );
        final sale = (await repository.watchCurrentDraft().first)!;
        final card = (await h.loyalty.card(code))!;
        await h.loyaltyCommands.select(
          SelectSaleCustomerCommand(
            saleId: sale.id,
            expectedEventId: sale.lastEventId,
            clienteId: h.customerId,
            cardId: card.cardId,
            assignmentEventId: card.assignmentEventId,
          ),
        );
        repository.selectDraft(sale.id);
        getIt.registerSingleton<CustomerLoyaltyCommandService>(
          h.loyaltyCommands,
        );
        getIt.registerSingleton<CustomerLoyaltyStore>(h.loyalty);
        getIt.registerSingleton<CustomerCardStore>(h.cards);
        getIt.registerSingleton<ClienteRepository>(
          ClienteRepositoryImpl(h.db.clienteDao),
        );
      });

      tearDown(() async {
        await getIt.reset();
        await h.db.close();
        await h.config.dispose();
      });

      Future<void> settle(WidgetTester tester) async {
        for (var i = 0; i < 5; i++) {
          await tester.pump(const Duration(milliseconds: 50));
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
        }
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }

      Future<void> open(WidgetTester tester) async {
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: CajaScreen(
                saleDraftRepository: repository,
                productoRepository: ProductoRepositoryImpl(
                  productoDao: h.db.productoDao,
                ),
                ventaBorradorCommandService: h.drafts,
              ),
            ),
          ),
        );
        await settle(tester);
      }

      for (final platform in [TargetPlatform.iOS, TargetPlatform.windows]) {
        testWidgets(
          'X quita solo el cliente de la venta actual y conserva tarjeta, puntos y productos en ${platform.name}',
          (tester) async {
            tester.view.physicalSize = Size(
              platform == TargetPlatform.windows ? 1280 : 360,
              800,
            );
            tester.view.devicePixelRatio = 1;
            addTearDown(tester.view.resetPhysicalSize);
            addTearDown(tester.view.resetDevicePixelRatio);
            final before = (await tester.runAsync(
              () => repository.watchCurrentDraft().first,
            ))!;
            final otherId = const Uuid().v4();
            await tester.runAsync(
              () => h.loyaltyCommands.select(
                SelectSaleCustomerCommand(
                  saleId: otherId,
                  expectedEventId: null,
                  clienteId: h.customerId,
                ),
              ),
            );
            final originalItems = await tester.runAsync(
              () => h.db.select(h.db.saleItems).get(),
            );
            final originalPoints = await tester.runAsync(
              () => h.db.select(h.db.loyaltyMovements).get(),
            );
            await open(tester);
            expect(find.text('Cliente: Ana'), findsOneWidget);
            final remove = find.byTooltip('Quitar cliente de esta venta');
            expect(remove.hitTestable(), findsOneWidget);
            await tester.tap(remove);
            await settle(tester);

            expect(remove, findsNothing);
            expect(find.byType(CustomerLoyaltyPanel), findsNothing);
            expect(find.text('Cliente quitado de esta venta.'), findsOneWidget);
            expect(
              find.text('Cobrar: ${SaleDraftDisplay.money(before.totalMinor)}'),
              findsOneWidget,
            );
            await tester.runAsync(() async {
              final after = (await repository.watchCurrentDraft().first)!;
              expect(after.id, before.id);
              expect(after.clienteId, isNull);
              expect(after.totalMinor, before.totalMinor);
              expect(after.pricingMode, before.pricingMode);
              expect(await h.db.select(h.db.saleItems).get(), originalItems);
              expect(
                await h.db.select(h.db.loyaltyMovements).get(),
                originalPoints,
              );
              expect(
                (await h.db.saleDao.findById(otherId))!.clienteId,
                h.customerId,
              );
              expect((await h.clientes.findById(h.customerId))!.active, isTrue);
              expect((await h.loyalty.card(code))!.clienteId, h.customerId);
              final selection = (await h.loyalty.selection(after.id))!;
              expect(selection.clienteId, isNull);
              expect(selection.cardId, isNull);
              expect(selection.assignmentEventId, isNull);
              final event = (await h.db.eventDao.obtenerEventoPorId(
                after.lastEventId!,
              ))!;
              expect(event.deliveryStatus, 'not_required');
              final refs = await h.db.select(h.db.eventRefs).get();
              final removalRefs = refs.where(
                (ref) => ref.eventId == event.eventId,
              );
              expect(removalRefs.length, mode == AppMode.standalone ? 0 : 1);
            });
            await tester.pumpWidget(const SizedBox.shrink());
            await settle(tester);
            await open(tester);
            expect(remove, findsNothing);
            expect(find.byType(CustomerLoyaltyPanel), findsNothing);
            await tester.pumpWidget(const SizedBox.shrink());
            await settle(tester);
          },
          variant: TargetPlatformVariant({platform}),
        );
      }
    });
  }
}
