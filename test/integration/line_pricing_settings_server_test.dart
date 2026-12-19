import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:pos_flutter/application/commands/ventas/agregar_producto_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/cambiar_precio_linea_venta_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/precio_linea_venta_borrador_command_service.dart';
import 'package:pos_flutter/application/commands/ventas/confirmar_venta_command.dart';
import 'package:pos_flutter/application/sync/line_pricing_availability.dart';
import 'package:pos_flutter/application/sync/sync_health_service.dart';
import 'package:pos_flutter/data/local/config/app_config_file_store.dart';
import 'package:pos_flutter/data/local/drift/drift_confirmed_sale_store.dart';
import 'package:pos_flutter/data/repositories/confirmed_sale_repository_impl.dart';
import 'package:pos_flutter/presentation/pages/pantalla_principal/line_pricing_settings_tile.dart';
import '../support/line_pricing_s5_terminal.dart';

void main() {
  final oldWarnings = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);
  tearDownAll(
    () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = oldWarnings,
  );
  final input = Platform.environment['POS_LINE_PRICING_SETTINGS_HTTP'];
  testWidgets(
    'Ajustes activa precio con health real, confirma lectores y entrega v3 aun desactivado',
    (tester) async {
      final previous = HttpOverrides.current;
      HttpOverrides.global = null;
      addTearDown(() => HttpOverrides.global = previous);
      final info = jsonDecode(File(input!).readAsStringSync()) as Map;
      expect(info['database'], 'pos_nest_test_line_s5');
      final url = info['url'] as String;
      late LinePricingS5Terminal a, b;
      late AppConfigFileStore store;
      late LinePricingAvailability gate;
      late SyncHealthService health;
      late http.Client client;
      late String saleId, itemId;
      await tester.runAsync(() async {
        final directory = await Directory(
          File(input).parent.path,
        ).createTemp('activation-http-');
        final run = const Uuid().v4();
        a = LinePricingS5Terminal(directory, 'settings-A-$run', url);
        b = LinePricingS5Terminal(directory, 'settings-B-$run', url);
        a.config.update(a.config.config.copyWith(cashEnabled: false));
        store = AppConfigFileStore(directoryProvider: () async => directory);
        await store.saveConfig(a.config.config);
        gate = LinePricingAvailability(
          config: a.config,
          endpoint: a.endpoint,
          store: a.capabilities,
        );
        client = http.Client();
        health = SyncHealthService(
          endpointConfig: a.endpoint,
          capabilityStore: a.capabilities,
          client: client,
        );
        final result = await health.check();
        expect(
          result.capabilities,
          containsAll(['offer_pricing_v2', 'line_pricing_v1']),
        );
        final product = await a.create(
          tracked: false,
          name: 'Precio desde Ajustes $run',
        );
        final pushed = await a.push(url).pushPendingEvents();
        expect(pushed.synced, 1);
        expect(pushed.rejected, 0);
        await a.drafts.agregar(
          AgregarProductoBorradorCommand(variantId: product.variantId),
        );
        final draft = (await a.db.saleDao.findDraft(
          a.context.userId,
          a.context.deviceId,
        ))!;
        saleId = draft.id;
        itemId = (await a.db.saleDao.items(saleId)).single.id;
        await expectLater(gate.requireCompatible(), throwsStateError);
      });
      addTearDown(() async {
        client.close();
        await a.dispose();
        await b.dispose();
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LinePricingSettingsTile(
              config: a.config,
              store: () => store,
              endpoint: a.endpoint,
              availability: () => gate,
              health: () => health,
            ),
          ),
        ),
      );
      Future<void> waitFor(bool Function() predicate) async {
        for (var i = 0; i < 200 && !predicate(); i++) {
          await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 10)),
          );
          await tester.pump();
        }
        expect(predicate(), isTrue);
      }

      await tester.tap(find.byType(SwitchListTile));
      await waitFor(() => find.byType(AlertDialog).evaluate().isNotEmpty);
      await tester.pumpAndSettle();
      await tester.tap(find.byType(CheckboxListTile));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(FilledButton, 'Activar'));
      await waitFor(() => a.config.config.linePriceEditingEnabled);
      await tester.pumpAndSettle();
      late String confirmationId;
      await tester.runAsync(() async {
        final reopened = await store.readConfig();
        expect(reopened.linePriceEditingEnabled, isTrue);
        expect(reopened.linePricingReadersEndpoint, url);
        await gate.requireCompatible();
        final sale = (await a.db.saleDao.findById(saleId))!;
        final service = PrecioLineaVentaBorradorCommandService(
          store: a.db.saleDao,
          events: a.edits,
          context: a.context,
          availability: gate,
        );
        await service.cambiarPrecioLinea(
          service.preparar(
            CambiarPrecioLineaVentaBorradorCommand(
              operationId: const Uuid().v4(),
              saleId: saleId,
              saleItemId: itemId,
              expectedVersion: sale.version,
              expectedDraftEventId: sale.lastEventId!,
              expectedTotalMinor: sale.totalMinor,
              expectedPriceSelection: 'inherit',
              action: 'set_manual',
              unitPriceMinor: 900,
            ),
          ),
        );
        final updated = (await a.db.saleDao.findById(saleId))!;
        confirmationId = await a.payments.confirmar(
          ConfirmarVentaCommand(
            saleId: saleId,
            expectedDraftEventId: updated.lastEventId!,
            expectedTotalMinor: 900,
            paymentMethod: 'transfer',
          ),
        );
      });
      await tester.tap(find.byType(SwitchListTile));
      await waitFor(() => !a.config.config.linePriceEditingEnabled);
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        await expectLater(gate.requireCompatible(), throwsStateError);
        final pushed = await a.push(url).pushPendingEvents();
        expect(pushed.synced, 1);
        expect(pushed.rejected, 0);
        await b.pull(url).pullAvailableEvents(limit: 2);
        final sale = (await ConfirmedSaleRepositoryImpl(
          DriftConfirmedSaleStore(b.db),
        ).watchSales().first).singleWhere((s) => s.id == saleId);
        expect(sale.totalMinor, 900);
        expect(sale.items.single.priceSelection, 'manual');
        expect(sale.items.single.manualPriceMetadata, isNotNull);
        final event = (await b.history.eventById(confirmationId))!;
        expect((await store.readConfig()).linePriceEditingEnabled, isFalse);
        final report = {
          'real_http': true,
          'production_capability_without_injection': true,
          'enabled_via_settings': true,
          'readers_confirmation_required': true,
          'disabled_before_delivery': true,
          'sale': event.toPushJson(),
        };
        File(
          '${File(input).parent.parent.path}/settings-http.json',
        ).writeAsStringSync(const JsonEncoder.withIndent('  ').convert(report));
      });
      client.close();
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    },
    skip: input == null,
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
