import 'package:pos_flutter/domain/caja/cash_cut_report.dart';
import 'package:pos_flutter/domain/caja/cash_session.dart';
import 'package:pos_flutter/domain/repositories/cash_cut_report_repository.dart';
import 'package:pos_flutter/application/commands/caja/cerrar_caja_command.dart';
import 'package:pos_flutter/application/commands/ventas/confirmar_venta_command.dart';
import 'package:pos_flutter/data/local/drift/drift_confirmed_sale_store.dart';
import 'package:pos_flutter/data/repositories/cash_cut_report_repository_impl.dart';
import 'package:pos_flutter/data/repositories/cash_repository_impl.dart';
import 'package:pos_flutter/data/repositories/confirmed_sale_repository_impl.dart';
import 'package:pos_flutter/presentation/pages/caja/cash_cut_print_screen.dart';
import 'package:pos_flutter/presentation/tickets/ticket_print_action.dart';
import '../../../support/cash_rounding_fixture.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/config/app_config_controller.dart';
import 'package:pos_flutter/application/config/app_config_store.dart';
import 'package:pos_flutter/application/commands/caja/abrir_caja_command.dart';
import 'package:pos_flutter/application/commands/local_command_context.dart';
import 'package:pos_flutter/application/sync/cash_rounding_availability.dart';
import 'package:pos_flutter/application/sync/projections/cash_projection_store.dart';
import 'package:pos_flutter/core/di/injection.dart';
import 'package:pos_flutter/presentation/pages/pantalla_principal/cash_rounding_settings_tile.dart';
import 'package:pos_flutter/presentation/pages/caja/payment_method_screen.dart';
import '../../../support/line_pricing_harness.dart';

class _Store implements AppConfigStore {
  AppConfig value = AppConfig.initial;
  @override
  Future<AppConfig> readConfig() async => value;
  @override
  Future<void> saveConfig(AppConfig config) async {
    value = config;
  }
}

class _Report implements CashCutReportRepository {
  _Report(this.report);
  final CashCutReport report;
  @override
  Future<CashCutReport> load(CashSession session) async => report;
}

void main() {
  testWidgets('vista de corte muestra ajuste separado y ventas originales', (
    tester,
  ) async {
    final h = LinePricingHarness(AppMode.standalone, withCash: true);
    addTearDown(h.close);
    final report = (await tester.runAsync(() async {
      await seedAmount(h, 12570);
      h.config.update(h.config.config.copyWith(cashRoundingEnabled: true));
      final sessionId = pricingId(805);
      await h.cash.abrir(
        AbrirCajaCommand(sessionId: sessionId, openingMinor: 10000),
      );
      final draft = (await h.db.saleDao.findById(h.saleId))!;
      await h.sales.confirmar(
        ConfirmarVentaCommand(
          saleId: h.saleId,
          expectedDraftEventId: draft.lastEventId!,
          expectedTotalMinor: 12570,
          expectedCashRoundingMinor: 30,
          receivedMinor: 20000,
        ),
      );
      await h.cash.cerrar(
        CerrarCajaCommand(sessionId: sessionId, countedMinor: 22600),
      );
      final session = (await CashRepositoryImpl(
        h.db,
      ).watchSession(sessionId).first).single;
      final repository = CashCutReportRepositoryImpl(
        h.db,
        ConfirmedSaleRepositoryImpl(DriftConfirmedSaleStore(h.db)),
      );
      return repository.load(session);
    }))!;
    await tester.pumpWidget(
      MaterialApp(
        home: CashCutPrintScreen(
          session: report.session,
          repository: _Report(report),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('Ajuste por redondeo de efectivo'), findsOneWidget);
    expect(find.text(r'$0.30'), findsOneWidget);
    final totals = tester
        .widget<TicketPrintAction>(find.byType(TicketPrintAction))
        .document!
        .totals;
    expect(totals, contains(('Ventas brutas', r'$125.70')));
    expect(totals, contains(('Ajuste por redondeo de efectivo', r'$0.30')));
    expect(totals, contains(('Efectivo esperado', r'$226.00')));
    expect(report.sales.single.totalMinor, 12570);
    expect(tester.takeException(), isNull);
  });

  for (final mode in AppMode.values) {
    testWidgets(
      'activar persiste; caja abierta bloquea; sin corte queda inoperable $mode',
      (tester) async {
        final h = LinePricingHarness(mode, withCash: true);
        addTearDown(h.close);
        addTearDown(() => getIt.reset());
        final store = _Store();
        getIt.registerSingleton<AppConfigController>(h.config);
        getIt.registerSingleton<AppConfigStore>(store);
        getIt.registerSingleton<LocalCommandContext>(h.context);
        getIt.registerSingleton<CashProjectionStore>(h.cashStore);
        getIt.registerSingleton<CashRoundingAvailability>(
          CashRoundingAvailability(h.config, h.endpoint, h.capabilities),
        );
        h.capabilities.values[h.endpoint.baseUrl] = ['cash_rounding_v1'];
        h.capabilities.throwOnRead = mode == AppMode.standalone;
        await tester.pumpWidget(
          const MaterialApp(home: Scaffold(body: CashRoundingSettingsTile())),
        );
        expect(
          tester.widget<SwitchListTile>(find.byType(SwitchListTile)).value,
          false,
        );
        await tester.tap(find.byType(SwitchListTile));
        await tester.pumpAndSettle();
        expect(h.config.config.cashRoundingEnabled, true);
        expect(store.value.cashRoundingEnabled, true);
        await h.cash.abrir(
          AbrirCajaCommand(sessionId: pricingId(800), openingMinor: 0),
        );
        await tester.tap(find.byType(SwitchListTile));
        await tester.pumpAndSettle();
        expect(find.textContaining('Cierra la caja'), findsOneWidget);
        expect(h.config.config.cashRoundingEnabled, true);
        h.config.update(h.config.config.copyWith(cashEnabled: false));
        await tester.pumpAndSettle();
        expect(
          tester.widget<SwitchListTile>(find.byType(SwitchListTile)).onChanged,
          null,
        );
        if (mode == AppMode.standalone) expect(h.capabilities.reads, 0);
      },
    );
  }
  testWidgets(
    'cobro muestra 126, cambio usa 126, transferencia conserva 125.70',
    (tester) async {
      final config = AppConfigController(
        AppConfig.initial.copyWith(cashRoundingEnabled: true),
      );
      addTearDown(config.dispose);
      await tester.pumpWidget(
        MaterialApp(
          home: PaymentMethodScreen(
            totalMinor: 12570,
            configController: config,
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text(r'Total a cobrar: $126.00'), findsOneWidget);
      expect(find.textContaining(r'Total original: $125.70'), findsOneWidget);
      await tester.enterText(
        find.byKey(const Key('cash_received_input')),
        '200',
      );
      await tester.pump();
      expect(find.text(r'$74.00'), findsOneWidget);
      await tester.tap(find.byKey(const Key('payment_tab_transfer')));
      await tester.pumpAndSettle();
      expect(find.text(r'Total a cobrar: $125.70'), findsOneWidget);
      await tester.tap(find.byKey(const Key('payment_tab_cash')));
      await tester.pumpAndSettle();
      expect(find.text(r'Total a cobrar: $126.00'), findsOneWidget);
    },
  );
}
