import 'dart:io';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/commands/clientes/crear_cliente_command.dart';
import 'package:pos_flutter/application/commands/customer_cards/customer_card_command_service.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/config/app_config_controller.dart';
import 'package:pos_flutter/application/sync/projections/customer_card_store.dart';
import 'package:pos_flutter/application/sync/projections/customer_loyalty_store.dart';
import 'package:pos_flutter/core/di/injection.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/drift/drift_confirmed_sale_store.dart';
import 'package:pos_flutter/data/repositories/cliente_repository_impl.dart';
import 'package:pos_flutter/data/repositories/cliente_resumen_repository_impl.dart';
import 'package:pos_flutter/data/repositories/confirmed_sale_repository_impl.dart';
import 'package:pos_flutter/data/repositories/customer_account_repository_impl.dart';
import 'package:pos_flutter/data/repositories/drift_customer_card_repository.dart';
import 'package:pos_flutter/data/repositories/loyalty_overview_repository_impl.dart';
import 'package:pos_flutter/domain/repositories/cliente_repository.dart';
import 'package:pos_flutter/domain/repositories/confirmed_sale_repository.dart';
import 'package:pos_flutter/domain/repositories/customer_account_repository.dart';
import 'package:pos_flutter/domain/repositories/customer_card_repository.dart';
import 'package:pos_flutter/domain/repositories/loyalty_overview_repository.dart';
import 'package:pos_flutter/presentation/pages/gestion_clientes/cliente_account_screen.dart';
import 'package:pos_flutter/presentation/pages/gestion_clientes/clientes_screen.dart';
import 'package:pos_flutter/presentation/pages/gestion_clientes/customer_cards/customer_cards_screen.dart';
import 'package:pos_flutter/presentation/pages/gestion_clientes/customer_cards/loyalty_overview_screen.dart';
import 'package:pos_flutter/presentation/pages/gestion_clientes/customer_cards/loyalty_program_screen.dart';

import '../../../../application/customer_cards/customer_cards_test.dart'
    as cards;
import '../../../../support/loyalty_redemption_harness.dart';

void main() {
  for (final mode in AppMode.values) {
    for (final embedded in [false, true]) {
      testWidgets(
        'tres destinos, ficha/configuración y regreso conservan origen ${mode.name}, embedded=$embedded',
        (tester) async {
          final h = await _setup(tester, mode);
          await tester.runAsync(() async {
            await h.prepare();
            await h.earn(credit: true);
          });
          await tester.pumpWidget(
            MaterialApp(
              home: ClientesScreen(
                embedded: embedded,
                repository: getIt<ClienteRepository>(),
                resumenRepository: ClienteResumenRepositoryImpl(h.db),
                commandService: h.clients,
              ),
            ),
          );
          await _settle(tester);
          for (final destination in [
            'Tarjetas de clientes',
            'Programa de puntos',
          ]) {
            await tester.tap(find.text(destination));
            await _settle(tester);
            expect(
              destination == 'Tarjetas de clientes'
                  ? find.byType(CustomerCardsScreen)
                  : find.byType(LoyaltyProgramScreen),
              findsOneWidget,
            );
            await tester.pageBack();
            await _settle(tester);
          }
          await tester.tap(find.text('Clientes con adeudo'));
          await tester.enterText(
            find.byKey(const Key('clientes_search_field')),
            'ana',
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Resumen de puntos'));
          await _settle(tester);
          expect(find.byType(LoyaltyOverviewScreen), findsOneWidget);
          await _visible(tester, find.byKey(const Key('loyalty_search')));
          await tester.enterText(
            find.byKey(const Key('loyalty_search')),
            'ana',
          );
          await _settle(tester);
          await _visible(tester, find.text('Ver cliente'));
          Focus.of(tester.element(find.text('Ver cliente'))).requestFocus();
          await tester.pump();
          await tester.sendKeyEvent(LogicalKeyboardKey.enter);
          await _settle(tester);
          expect(find.byType(ClienteAccountScreen), findsOneWidget);
          expect(
            tester
                .widget<ClienteAccountScreen>(find.byType(ClienteAccountScreen))
                .cliente
                .id,
            h.customerId,
          );
          await tester.pageBack();
          await _settle(tester);
          expect(
            tester
                .widget<TextField>(find.byKey(const Key('loyalty_search')))
                .controller!
                .text,
            'ana',
          );
          await _visible(tester, find.text('Configurar programa'), down: false);
          await tester.tap(find.text('Configurar programa'));
          await _settle(tester);
          expect(find.byType(LoyaltyProgramScreen), findsOneWidget);
          await tester.enterText(
            find.widgetWithText(TextField, 'Nombre del programa'),
            'Club actualizado',
          );
          await tester.enterText(
            find.widgetWithText(
              TextField,
              'Meta de puntos para obtener un beneficio',
            ),
            '40',
          );
          await _visible(tester, find.text('Guardar configuración'));
          await tester.tap(find.text('Guardar configuración'));
          await _settle(tester);
          await tester.pageBack();
          await _settle(tester);
          await _visible(tester, find.text('Club actualizado'), down: false);
          expect(find.text('Meta vigente: 40 puntos'), findsOneWidget);
          expect(
            tester
                .widget<TextField>(find.byKey(const Key('loyalty_search')))
                .controller!
                .text,
            'ana',
          );
          await tester.pageBack();
          await _settle(tester);
          expect(
            tester
                .widget<TextField>(
                  find.byKey(const Key('clientes_search_field')),
                )
                .controller!
                .text,
            'ana',
          );
          expect(
            tester.widget<TabBar>(find.byType(TabBar)).controller!.index,
            1,
          );
          expect(find.text('Ana'), findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pumpAndSettle();
        },
      );
    }

    testWidgets(
      'programa, compra y canje reales actualizan elegibilidad y saldo sin reabrir ${mode.name}',
      (tester) async {
        final h = await _setup(tester, mode);
        await tester.runAsync(() async {
          await h.prepare();
          await h.earn();
        });
        await tester.pumpWidget(
          const MaterialApp(home: LoyaltyOverviewScreen()),
        );
        await _settle(tester);
        await _visible(tester, find.text('Ver cliente'));
        expect(find.text('Puede canjear'), findsOneWidget);
        await _mutate(tester, () => h.program(5));
        await _settle(tester);
        expect(find.text('Puede canjear'), findsNothing);
        await _mutate(tester, h.earn);
        await _settle(tester);
        expect(find.text('Puede canjear'), findsOneWidget);
        expect(find.text('Disponible actual: 8 puntos'), findsOneWidget);
        await _mutate(
          tester,
          () async => h.loyaltyCommands.redeem(await h.intent()),
        );
        await _settle(tester);
        expect(find.text('Puede canjear'), findsNothing);
        expect(find.text('Disponible actual: 3 puntos'), findsOneWidget);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );

    testWidgets(
      'pantalla real: búsqueda fuera de página, filtros/refresh solo lectura y cero red/capacidades ${mode.name}',
      (tester) async {
        final h = await _setup(tester, mode);
        await tester.runAsync(() async {
          await h.prepare();
          for (var i = 0; i < 13; i++) {
            h.customerId = await h.clients.crearCliente(
              CrearClienteCommand(
                nombre: 'Cliente ${i.toString().padLeft(2, '0')}',
                telefono: '001${i.toString().padLeft(2, '0')}',
              ),
            );
            await h.earn();
          }
          await h.db.syncCheckpointDao.actualizarLastFullPullServerSequence(
            9,
            pulledAt: DateTime(2026, 12, 18),
          );
          await h.db.customStatement('PRAGMA query_only=ON');
        });
        final before = await tester.runAsync(() => _contents(h.db));
        final caps = h.capabilities.reads;
        var attempts = 0;
        await HttpOverrides.runZoned(
          () async {
            await tester.pumpWidget(
              const MaterialApp(home: LoyaltyOverviewScreen()),
            );
            await _settle(tester);
            await _visible(tester, find.byKey(const Key('loyalty_next')));
            expect(find.text('Mostrando 1–10 de 13'), findsOneWidget);
            await tester.tap(find.byKey(const Key('loyalty_next')));
            await _settle(tester);
            await _visible(tester, find.byKey(const Key('loyalty_previous')));
            expect(find.text('Mostrando 11–13 de 13'), findsOneWidget);
            await _visible(
              tester,
              find.byKey(const Key('loyalty_search')),
              down: false,
            );
            await tester.enterText(
              find.byKey(const Key('loyalty_search')),
              '00112',
            );
            await _settle(tester);
            await _visible(tester, find.text('Ver cliente'));
            expect(find.text('Cliente 12'), findsOneWidget);
            expect(find.text('Puesto global #13'), findsOneWidget);
            expect(find.text('Mostrando 1–1 de 1'), findsOneWidget);
            await _visible(tester, find.text('Más compras'), down: false);
            await tester.tap(find.text('Más compras'));
            await tester.pumpAndSettle();
            await tester.tap(find.text('Más puntos generados').last);
            await _settle(tester);
            await _visible(tester, find.text('Este mes'), down: false);
            await tester.tap(find.text('Este mes'));
            await tester.pumpAndSettle();
            await tester.tap(find.text('Hoy').last);
            await _settle(tester);
            await tester.tap(find.byTooltip('Actualizar lectura local'));
            await _settle(tester);
            expect(await tester.runAsync(() => _contents(h.db)), before);
            expect(h.capabilities.reads, caps);
          },
          createHttpClient: (_) {
            attempts++;
            throw StateError('No se permite red en la consulta');
          },
        );
        expect(attempts, 0);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox.shrink());
        await tester.pumpAndSettle();
      },
    );
  }
}

Future<LoyaltyRedemptionHarness> _setup(
  WidgetTester tester,
  AppMode mode,
) async {
  await tester.binding.setSurfaceSize(const Size(900, 1600));
  addTearDown(() => tester.binding.setSurfaceSize(null));
  final h = LoyaltyRedemptionHarness(mode: mode);
  getIt.registerSingleton<AppConfigController>(h.config);
  getIt.registerSingleton<CustomerCardStore>(h.cards);
  getIt.registerSingleton<CustomerLoyaltyStore>(h.loyalty);
  getIt.registerSingleton<CustomerCardRepository>(
    DriftCustomerCardRepository(h.cards),
  );
  getIt.registerSingleton<CustomerCardCommandService>(
    cards.service(h, caps: h.capabilities),
  );
  getIt.registerSingleton<ClienteRepository>(
    ClienteRepositoryImpl(h.db.clienteDao),
  );
  getIt.registerSingleton<CustomerAccountRepository>(
    CustomerAccountRepositoryImpl(h.db),
  );
  getIt.registerSingleton<ConfirmedSaleRepository>(
    ConfirmedSaleRepositoryImpl(DriftConfirmedSaleStore(h.db)),
  );
  getIt.registerFactory<LoyaltyOverviewRepository>(
    () => LoyaltyOverviewRepositoryImpl(h.db, mode: h.config.mode),
  );
  addTearDown(() async {
    await tester.pumpWidget(const SizedBox.shrink());
    await _settle(tester);
    await tester.runAsync(h.db.close);
    await h.config.dispose();
    await getIt.reset();
  });
  return h;
}

Future<void> _settle(WidgetTester tester) async {
  final reader = getIt.isRegistered<LoyaltyOverviewRepository>()
      ? getIt<LoyaltyOverviewRepository>() as LoyaltyOverviewRepositoryImpl
      : null;
  var quiet = 0;
  for (var i = 0; i < 500; i++) {
    var idle = reader == null;
    if (reader != null) {
      unawaited(reader.waitForPendingReads().then((_) => idle = true));
    }
    await tester.runAsync(
      () => Future<void>.delayed(const Duration(milliseconds: 10)),
    );
    await tester.pump(const Duration(milliseconds: 40));
    if (idle &&
        !tester.binding.hasScheduledFrame &&
        find.byType(CircularProgressIndicator).evaluate().isEmpty) {
      // Permite que Drift publique la invalidación del comando y que la nueva
      // lectura entre en la cola antes de considerar estable un dato previo.
      if (++quiet == 5) return;
    } else {
      quiet = 0;
    }
  }
  fail('La pantalla debe resolver sus lecturas reales y animaciones');
}

Future<void> _visible(
  WidgetTester tester,
  Finder target, {
  bool down = true,
}) async {
  if (target.evaluate().isEmpty) {
    await tester.scrollUntilVisible(
      target,
      down ? 400 : -400,
      scrollable: find.byType(Scrollable).first,
      maxScrolls: 80,
    );
  }
  await tester.ensureVisible(target);
  await tester.pumpAndSettle();
}

Future<Map<String, Object?>> _contents(AppDatabase db) async => {
  for (final table in db.allTables)
    table.actualTableName:
        (await db
                .customSelect(
                  'SELECT * FROM "${table.actualTableName}" ORDER BY rowid',
                )
                .get())
            .map((row) => row.data)
            .toList(),
};

// Drift puede iniciar una lectura en la zona simulada mientras el comando usa
// I/O real. Bombear ambas zonas permite finalizar las reservas sin bloquearlas.
Future<void> _mutate(
  WidgetTester tester,
  Future<void> Function() operation,
) async {
  var done = false;
  Object? error;
  await tester.runAsync(() async {
    unawaited(
      operation().then(
        (_) {
          done = true;
        },
        onError: (Object value) {
          error = value;
          done = true;
        },
      ),
    );
  });
  for (var i = 0; !done && i < 100; i++) {
    await _settle(tester);
  }
  expect(
    done,
    isTrue,
    reason: 'El comando debe terminar con la consulta activa',
  );
  if (error != null) throw error!;
}
