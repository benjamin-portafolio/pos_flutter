import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/commands/ventas/venta_borrador_command_service.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/config/app_config_controller.dart';
import 'package:pos_flutter/application/reports/reports_access_service.dart';
import 'package:pos_flutter/core/di/injection.dart';
import 'package:pos_flutter/domain/repositories/confirmed_sale_repository.dart';
import 'package:pos_flutter/domain/repositories/producto_repository.dart';
import 'package:pos_flutter/domain/repositories/sale_draft_repository.dart';
import 'package:pos_flutter/domain/ventas/confirmed_sale.dart';
import 'package:pos_flutter/presentation/pages/caja/barcode/physical_barcode_reader.dart';
import 'package:pos_flutter/presentation/pages/caja/caja_screen.dart';
import 'package:pos_flutter/presentation/pages/informes/reports_access_settings_screen.dart';
import 'package:pos_flutter/presentation/pages/informes/reports_password_dialog.dart';
import 'package:pos_flutter/presentation/pages/informes/reports_screen.dart';
import 'package:pos_flutter/presentation/pages/pantalla_principal/home_screen.dart';

import '../../../support/fake_reports_access_service.dart';
import '../../../support/fake_reports_producto_repository.dart';
import '../../../support/fake_sale_draft_repository.dart';
import '../../../support/fake_venta_borrador_command_service.dart';

void main() {
  late FakeReportsAccessService access;
  setUp(() => access = FakeReportsAccessService());
  tearDown(() async {
    debugDefaultTargetPlatformOverride = null;
    await getIt.reset();
  });

  Future<void> tap(WidgetTester tester, String text) async {
    await tester.ensureVisible(find.text(text));
    await tester.tap(find.text(text));
    await tester.pumpAndSettle();
  }

  Finder field(String key) => find.byKey(ValueKey(key));

  Future<void> settings(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(home: ReportsAccessSettingsScreen(service: access)),
    );
    await tester.pumpAndSettle();
  }

  Future<void> newPassword(
    WidgetTester tester,
    String value, {
    String? confirmation,
  }) async {
    await tester.enterText(field('reports_new_password'), value);
    await tester.enterText(
      field('reports_confirm_password'),
      confirmation ?? value,
    );
  }

  testWidgets(
    'configura, valida, cambia y quita sin exigir nueva contraseña al quitar',
    (tester) async {
      await settings(tester);
      expect(find.text('Protección desactivada'), findsOneWidget);
      await tap(tester, 'Poner contraseña');
      expect(find.text('Escribe una contraseña.'), findsOneWidget);
      await newPassword(tester, 'clave', confirmation: 'otra');
      await tap(tester, 'Poner contraseña');
      expect(find.text('Las contraseñas no coinciden.'), findsOneWidget);
      expect(access.password, isNull);
      await newPassword(tester, 'clave');
      await tap(tester, 'Poner contraseña');
      expect(access.password, 'clave');
      expect(find.text('Protección activada'), findsOneWidget);
      await tester.enterText(field('reports_current_password'), 'incorrecta');
      await newPassword(tester, 'nueva');
      await tap(tester, 'Cambiar contraseña');
      expect(access.password, 'clave');
      expect(find.text('La contraseña actual es incorrecta.'), findsOneWidget);
      await tester.enterText(field('reports_current_password'), 'clave');
      await tap(tester, 'Cambiar contraseña');
      expect(access.password, 'nueva');
      await tap(tester, 'Quitar contraseña');
      expect(find.text('Escribe la contraseña actual.'), findsOneWidget);
      await tester.enterText(field('reports_current_password'), 'incorrecta');
      await tap(tester, 'Quitar contraseña');
      expect(access.password, 'nueva');
      await tester.enterText(field('reports_current_password'), 'nueva');
      await tap(tester, 'Quitar contraseña');
      expect(access.password, isNull);
      expect(find.text('Protección desactivada'), findsOneWidget);
      await newPassword(tester, 'otra');
      await tap(tester, 'Poner contraseña');
      expect(access.password, 'otra');
    },
  );

  testWidgets('errores de lectura/escritura no muestran un cambio exitoso', (
    tester,
  ) async {
    access.failRead = true;
    await settings(tester);
    expect(find.text('Poner contraseña'), findsNothing);
    access.failRead = false;
    await tap(tester, 'Reintentar');
    access.failWrite = true;
    await newPassword(tester, 'clave');
    await tap(tester, 'Poner contraseña');
    expect(
      find.text('No se pudo guardar el cambio. Intenta de nuevo.'),
      findsOneWidget,
    );
    expect(access.password, isNull);
    expect(find.text('Protección desactivada'), findsOneWidget);
  });

  Future<void> home(WidgetTester tester) async {
    tester.view.physicalSize = const Size(1000, 1000);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final products = FakeReportsProductoRepository();
    addTearDown(products.controller.close);
    getIt.registerSingleton<ReportsAccessService>(access);
    getIt.registerSingleton<AppConfigController>(
      AppConfigController(AppConfig.initial),
    );
    getIt.registerSingleton<SaleDraftRepository>(FakeSaleDraftRepository());
    getIt.registerSingleton<ProductoRepository>(products);
    getIt.registerSingleton<VentaBorradorCommandService>(
      FakeVentaBorradorCommandService(),
    );
    getIt.registerSingleton<ConfirmedSaleRepository>(_Sales());
    await tester.pumpWidget(const MaterialApp(home: HomeScreen()));
    await tester.pumpAndSettle();
  }

  Future<void> tab(WidgetTester tester, String label) async {
    await tester.tap(
      find.descendant(
        of: find.byType(BottomNavigationBar),
        matching: find.text(label),
      ),
    );
    await tester.pumpAndSettle();
  }

  int selectedTab(WidgetTester tester) => tester
      .widget<BottomNavigationBar>(find.byType(BottomNavigationBar))
      .currentIndex;

  testWidgets(
    'exige contraseña cada entrada; error/cancelar no montan Informes',
    (tester) async {
      access.password = 'clave';
      await home(tester);
      await tab(tester, 'Informes');
      expect(find.byType(ReportsPasswordDialog), findsOneWidget);
      expect(find.byType(ReportsScreen), findsNothing);
      expect(selectedTab(tester), 2);
      await tester.enterText(field('reports_access_password'), 'incorrecta');
      await tap(tester, 'Entrar');
      expect(find.text('Contraseña incorrecta.'), findsOneWidget);
      expect(find.byType(ReportsScreen), findsNothing);
      await tap(tester, 'Cancelar');
      expect(selectedTab(tester), 2);
      await tab(tester, 'Informes');
      await tester.enterText(field('reports_access_password'), 'clave');
      await tap(tester, 'Entrar');
      expect(find.byType(ReportsScreen), findsOneWidget);
      expect(selectedTab(tester), 0);
      await tab(tester, 'Caja');
      await tab(tester, 'Informes');
      expect(find.byType(ReportsPasswordDialog), findsOneWidget);
      expect(find.byType(ReportsScreen), findsNothing);
      await tap(tester, 'Cancelar');
      access.password = null;
      await tab(tester, 'Informes');
      expect(find.byType(ReportsPasswordDialog), findsNothing);
      expect(find.byType(ReportsScreen), findsOneWidget);
    },
  );

  testWidgets(
    'lectura fallida deniega acceso; reintentar vuelve a pedir contraseña',
    (tester) async {
      access.password = 'clave';
      access.failRead = true;
      await home(tester);
      await tab(tester, 'Informes');
      expect(find.byType(ReportsScreen), findsNothing);
      expect(selectedTab(tester), 2);
      access.failRead = false;
      await tab(tester, 'Informes');
      await tester.enterText(field('reports_access_password'), 'clave');
      access.failRead = true;
      await tap(tester, 'Entrar');
      expect(
        find.text('No se pudo verificar la contraseña. Intenta de nuevo.'),
        findsOneWidget,
      );
      expect(find.byType(ReportsScreen), findsNothing);
      await tap(tester, 'Cancelar');
    },
  );

  testWidgets('verificación en curso bloquea doble envío y volver atrás', (
    tester,
  ) async {
    access.password = 'clave';
    access.pendingCheck = Completer<bool>();
    await home(tester);
    await tab(tester, 'Informes');
    await tester.enterText(field('reports_access_password'), 'clave');
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.pump();
    await tester.testTextInput.receiveAction(TextInputAction.done);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(access.checks, 1);
    expect(find.byType(ReportsScreen), findsNothing);
    expect(find.byType(ReportsPasswordDialog), findsOneWidget);
    access.pendingCheck!.complete(true);
    await tester.pumpAndSettle();
    expect(find.byType(ReportsScreen), findsOneWidget);
  });

  testWidgets(
    'cancelar restaura el lector físico que estaba activo en Caja',
    (tester) async {
      access.password = 'clave';
      await home(tester);
      final caja = tester.state<CajaScreenState>(find.byType(CajaScreen));
      final reader = tester.state<PhysicalBarcodeReaderState>(
        find.byType(PhysicalBarcodeReader),
      );
      reader.enableReader();
      await tester.pumpAndSettle();
      expect(caja.isReaderEnabled, isTrue);
      await tab(tester, 'Informes');
      expect(caja.isReaderEnabled, isFalse);
      await tap(tester, 'Cancelar');
      expect(caja.isReaderEnabled, isTrue);
      await tester.pumpWidget(const SizedBox.shrink());
      await tester.pumpAndSettle();
    },
    variant: TargetPlatformVariant.only(TargetPlatform.windows),
  );
}

class _Sales implements ConfirmedSaleRepository {
  @override
  Stream<List<ConfirmedSale>> watchSales() => Stream.value([]);
}
