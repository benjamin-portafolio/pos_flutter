import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/config/app_config_controller.dart';
import 'package:pos_flutter/application/config/app_config_store.dart';
import 'package:pos_flutter/domain/ventas/card_payment.dart';
import 'package:pos_flutter/presentation/pages/caja/card_payment_content.dart';
import 'package:pos_flutter/presentation/pages/pantalla_principal/card_payment_settings_screen.dart';

class ConfigStore implements AppConfigStore {
  AppConfig value = AppConfig.initial;
  @override
  Future<AppConfig> readConfig() async => value;
  @override
  Future<void> saveConfig(AppConfig config) async {
    value = config;
  }
}

void main() {
  testWidgets(
    'ajustes: comisión requerida, extra apagado, guardar y conservar configuración',
    (tester) async {
      final config = AppConfigController(AppConfig.initial);
      addTearDown(config.dispose);
      final store = ConfigStore();
      await tester.pumpWidget(
        MaterialApp(
          home: CardPaymentSettingsScreen(config: config, store: store),
        ),
      );
      final switches = tester
          .widgetList<SwitchListTile>(find.byType(SwitchListTile))
          .toList();
      expect(switches[0].value, false);
      expect(switches[1].value, false);
      await tester.tap(find.text('Aceptar pagos con tarjeta'));
      await tester.pump();
      await tester.ensureVisible(find.text('Guardar configuración'));
      await tester.tap(find.text('Guardar configuración'));
      await tester.pump();
      expect(find.textContaining('Captura un porcentaje'), findsOneWidget);
      expect(store.value.cardPaymentsEnabled, false);
      await tester.enterText(
        find.byKey(const Key('card_commission_input')),
        '6',
      );
      await tester.pump();
      expect(find.text(r'$188.00'), findsOneWidget);
      await tester.ensureVisible(find.byKey(const Key('card_charge_customer')));
      await tester.tap(find.byKey(const Key('card_charge_customer')));
      await tester.pump();
      expect(find.text(r'$212.77'), findsOneWidget);
      await tester.ensureVisible(find.text('Guardar configuración'));
      await tester.tap(find.text('Guardar configuración'));
      await tester.pumpAndSettle();
      expect(store.value.cardPaymentsEnabled, true);
      expect(store.value.cardCommissionBps, 600);
      expect(store.value.cardChargeCustomer, true);
      final restored = AppConfig.fromJson(store.value.toJson());
      expect(restored.cardCommissionBps, 600);
      expect(restored.cardChargeCustomer, true);
    },
  );
  for (final size in [const Size(320, 740), const Size(800, 1280)]) {
    testWidgets(
      'cobro muestra desglose, referencia y bloqueo de doble envío $size',
      (tester) async {
        await tester.binding.setSurfaceSize(size);
        addTearDown(() => tester.binding.setSurfaceSize(null));
        String? reference;
        Widget app(bool processing) => MaterialApp(
          home: Scaffold(
            body: CardPaymentContent(
              totalMinor: 20000,
              payment: CardPayment.calculate(
                saleMinor: 20000,
                commissionBps: 600,
                chargeCustomer: true,
              ),
              processing: processing,
              enabled: true,
              onConfirm: (s) => reference = s,
            ),
          ),
        );
        await tester.pumpWidget(app(false));
        expect(find.text(r'$212.77'), findsOneWidget);
        expect(find.text('Neto estimado en cuenta'), findsOneWidget);
        await tester.enterText(
          find.byKey(const Key('card_reference_input')),
          'AUTH-6',
        );
        await tester.tap(find.byKey(const Key('confirm_card_payment')));
        expect(reference, 'AUTH-6');
        await tester.pumpWidget(app(true));
        await tester.pump();
        expect(
          tester
              .widget<FilledButton>(
                find.byKey(const Key('confirm_card_payment')),
              )
              .onPressed,
          isNull,
        );
        expect(tester.takeException(), isNull);
      },
    );
  }
}
