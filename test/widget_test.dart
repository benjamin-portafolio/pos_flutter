import 'package:flutter/material.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/config/app_config_controller.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/core/di/injection.dart';
import 'package:pos_flutter/application/commands/ventas/venta_borrador_command_service.dart';
import 'package:pos_flutter/domain/repositories/producto_repository.dart';
import 'package:pos_flutter/domain/repositories/sale_draft_repository.dart';
import 'package:pos_flutter/main.dart';

import 'support/fake_sale_draft_repository.dart';
import 'support/fake_producto_repository.dart';
import 'support/fake_venta_borrador_command_service.dart';

class _MenuProductoRepository extends FakeProductoRepository {
  @override
  Stream<int> watchVariantesActivasCount() => Stream.value(0);
}

void main() {
  setUp(() {
    getIt.registerSingleton<AppConfigController>(
      AppConfigController(AppConfig.initial.copyWith(setupCompleted: true)),
    );
    getIt.registerSingleton<SaleDraftRepository>(FakeSaleDraftRepository());
    getIt.registerSingleton<ProductoRepository>(_MenuProductoRepository());
    getIt.registerSingleton<VentaBorradorCommandService>(
      FakeVentaBorradorCommandService(),
    );
  });
  tearDown(() => getIt.reset());
  testWidgets('Caja y menú siguen el nombre comercial guardado', (
    tester,
  ) async {
    final controller = getIt<AppConfigController>();
    controller.update(controller.config.copyWith(businessName: 'Mi tienda'));
    await tester.pumpWidget(const MainApp());
    expect(find.text('Mi tienda'), findsOneWidget);
    await tester.tap(find.byIcon(Icons.menu));
    await tester.pumpAndSettle();
    expect(find.text('Mi tienda'), findsNWidgets(2));
    expect(find.text('M'), findsOneWidget);
    controller.update(
      controller.config.copyWith(businessName: 'Abarrotes Sol'),
    );
    await tester.pumpAndSettle();
    expect(find.text('Abarrotes Sol'), findsNWidgets(2));
    expect(find.text('A'), findsOneWidget);
    expect(find.text('Mi tienda'), findsNothing);
    expect(find.text('PASTOR'), findsNothing);
  });

  testWidgets('renders main app shell', (tester) async {
    await tester.pumpWidget(const MainApp());

    expect(find.text('PASTOR'), findsOneWidget);
    expect(find.text('Artículos'), findsWidgets);
    expect(find.text('Caja'), findsOneWidget);
  });
}
