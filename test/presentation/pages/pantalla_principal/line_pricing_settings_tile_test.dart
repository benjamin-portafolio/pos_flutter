import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/config/app_config_controller.dart';
import 'package:pos_flutter/application/config/app_config_store.dart';
import 'package:pos_flutter/application/commands/ventas/cambiar_precio_linea_venta_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/precio_linea_venta_borrador_command_service.dart';
import 'package:pos_flutter/application/sync/line_pricing_availability.dart';
import 'package:pos_flutter/application/sync/models/sync_health_check.dart';
import 'package:pos_flutter/application/sync/sync_endpoint_config.dart';
import 'package:pos_flutter/application/sync/sync_health_service.dart';
import 'package:pos_flutter/data/local/config/app_config_file_store.dart';
import 'package:pos_flutter/presentation/pages/pantalla_principal/line_pricing_settings_tile.dart';
import '../../../support/line_pricing_harness.dart';

class _ConfigStore implements AppConfigStore {
  AppConfig value = AppConfig.initial;
  bool fail = false;
  @override
  Future<AppConfig> readConfig() async => value;
  @override
  Future<void> saveConfig(AppConfig config) async {
    if (fail) throw StateError('Disco no disponible');
    value = config;
  }
}

class _Health extends SyncHealthService {
  _Health(this.caps, this.endpoint) : super(endpointConfig: endpoint);
  final PricingCapabilities caps;
  final SyncEndpointConfig endpoint;
  List<String> values = ['offer_pricing_v2', 'line_pricing_v1'];
  int calls = 0;
  @override
  Future<SyncHealthCheck> check() async {
    calls++;
    await caps.write(endpoint.baseUrl, values);
    return SyncHealthCheck(
      statusCode: 200,
      body: '{}',
      status: 'ok',
      latestServerSequence: 0,
      serverTime: DateTime.utc(2026),
      capabilities: values,
    );
  }
}

void main() {
  testWidgets(
    'Local: Ajustes activa el motor, persiste y desactiva sin perder precio ni retry',
    (tester) async {
      final h = LinePricingHarness(AppMode.standalone);
      await tester.runAsync(() async {
        await h.catalog();
        await h.seed();
      });
      final directory = (await tester.runAsync(
        () => Directory.systemTemp.createTemp('line-price-settings-'),
      ))!;
      final store = AppConfigFileStore(
        directoryProvider: () async => directory,
      );
      final availability = LinePricingAvailability(
        config: h.config,
        endpoint: h.endpoint,
        store: h.capabilities,
      );
      addTearDown(() async {
        await h.close();
        await directory.delete(recursive: true);
      });
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: LinePricingSettingsTile(
              config: h.config,
              store: () => store,
              endpoint: h.endpoint,
              availability: () =>
                  throw StateError('No consulta remota en local'),
              health: () => throw StateError('No health en local'),
            ),
          ),
        ),
      );
      expect(availability.editsEnabled, isFalse);
      await tester.tap(find.byType(SwitchListTile));
      for (
        var i = 0;
        i < 100 && !h.config.config.linePriceEditingEnabled;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(availability.editsEnabled, isTrue);
      expect(
        (await tester.runAsync(store.readConfig))!.linePriceEditingEnabled,
        isTrue,
      );
      final prices = PrecioLineaVentaBorradorCommandService(
        store: h.db.saleDao,
        events: h.events,
        context: h.context,
        availability: availability,
      );
      final draft = (await tester.runAsync(
        () => h.db.saleDao.findById(h.saleId),
      ))!;
      final intent = prices.preparar(
        CambiarPrecioLineaVentaBorradorCommand(
          operationId: pricingId(701),
          saleId: h.saleId,
          saleItemId: h.itemId,
          expectedVersion: draft.version,
          expectedDraftEventId: draft.lastEventId!,
          expectedTotalMinor: draft.totalMinor,
          expectedPriceSelection: 'inherit',
          action: 'set_manual',
          unitPriceMinor: 920,
        ),
      );
      final result = await tester.runAsync(
        () => prices.cambiarPrecioLinea(intent),
      );
      expect(result!.applied, isTrue);
      await tester.tap(find.byType(SwitchListTile));
      for (var i = 0; i < 100 && h.config.config.linePriceEditingEnabled; i++) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      await tester.pumpAndSettle();
      expect(h.config.config.linePriceEditingEnabled, isFalse);
      await tester.runAsync(() async {
        expect(
          (await prices.cambiarPrecioLinea(intent)).toJson(),
          result.toJson(),
        );
        expect(
          (await h.db.saleDao.items(h.saleId)).single.snapshot.unitPriceMinor,
          920,
        );
        expect(await h.db.select(h.db.eventRefs).get(), isEmpty);
        await expectLater(availability.requireCompatible(), throwsStateError);
      });
      expect(h.capabilities.reads, 0);
    },
  );

  group('Servidor', () {
    late AppConfigController config;
    late _ConfigStore store;
    late PricingCapabilities caps;
    late SyncEndpointConfig endpoint;
    late LinePricingAvailability availability;
    late _Health health;
    setUp(() {
      config = AppConfigController(
        AppConfig.initial.copyWith(mode: AppMode.serverSync),
      );
      store = _ConfigStore();
      caps = PricingCapabilities();
      endpoint = SyncEndpointConfig(initialBaseUrl: 'http://127.0.0.1:3000');
      availability = LinePricingAvailability(
        config: config,
        endpoint: endpoint,
        store: caps,
      );
      health = _Health(caps, endpoint);
    });
    tearDown(() => config.dispose());
    Future<void> open(WidgetTester t) => t.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: LinePricingSettingsTile(
            config: config,
            store: () => store,
            endpoint: endpoint,
            availability: () => availability,
            health: () => health,
          ),
        ),
      ),
    );
    Future<void> enable(WidgetTester t) async {
      await t.tap(find.byType(SwitchListTile));
      await t.pumpAndSettle();
      expect(
        t
            .widget<FilledButton>(find.widgetWithText(FilledButton, 'Activar'))
            .onPressed,
        isNull,
      );
      await t.tap(find.byType(CheckboxListTile));
      await t.pumpAndSettle();
      await t.tap(find.widgetWithText(FilledButton, 'Activar'));
      await t.pumpAndSettle();
    }

    testWidgets(
      'exige confirmación real del operador, permite offline y bloquea otro endpoint',
      (t) async {
        await open(t);
        await enable(t);
        expect(store.value.linePriceEditingEnabled, isTrue);
        expect(store.value.linePricingReadersEndpoint, endpoint.baseUrl);
        await availability.requireCompatible();
        final reopened = AppConfigController(
          AppConfig.fromJson(store.value.toJson()),
        );
        addTearDown(reopened.dispose);
        await LinePricingAvailability(
          config: reopened,
          endpoint: endpoint,
          store: caps,
        ).requireCompatible();
        expect(health.calls, 1);
        endpoint.updateFromInput('http://127.0.0.1:4000');
        await expectLater(availability.requireCompatible(), throwsStateError);
      },
    );
    testWidgets(
      'sin ambas capacidades no habilita ni pide confirmar lectores',
      (t) async {
        health.values = ['offer_pricing_v2'];
        await open(t);
        await t.tap(find.byType(SwitchListTile));
        await t.pumpAndSettle();
        expect(config.config.linePriceEditingEnabled, isFalse);
        expect(find.byType(AlertDialog), findsNothing);
        expect(find.textContaining('Actualiza el servidor'), findsOneWidget);
      },
    );
    testWidgets(
      'cancelar no habilita; cambiar endpoint durante diálogo no acredita el nuevo',
      (t) async {
        await open(t);
        await t.tap(find.byType(SwitchListTile));
        await t.pumpAndSettle();
        await t.tap(find.text('Cancelar'));
        await t.pumpAndSettle();
        expect(config.config.linePriceEditingEnabled, isFalse);
        await t.tap(find.byType(SwitchListTile));
        await t.pumpAndSettle();
        endpoint.updateFromInput('http://127.0.0.1:4000');
        await t.tap(find.byType(CheckboxListTile));
        await t.pumpAndSettle();
        await t.tap(find.widgetWithText(FilledButton, 'Activar'));
        await t.pumpAndSettle();
        expect(config.config.linePricingReadersEndpoint, isNull);
        expect(config.config.linePriceEditingEnabled, isFalse);
      },
    );
    testWidgets(
      'fallo de persistencia no abre el gate; desactivar offline no consulta health',
      (t) async {
        store.fail = true;
        await open(t);
        await enable(t);
        expect(config.config.linePriceEditingEnabled, isFalse);
        store.fail = false;
        await enable(t);
        final calls = health.calls;
        await t.tap(find.byType(SwitchListTile));
        await t.pumpAndSettle();
        expect(config.config.linePriceEditingEnabled, isFalse);
        expect(store.value.linePricingReadersEndpoint, isNull);
        expect(health.calls, calls);
      },
    );
  });
}
