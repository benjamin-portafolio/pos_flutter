import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/core/di/injection.dart';
import 'package:pos_flutter/application/commands/proveedores/supplier_order_layout_command_service.dart';
import 'package:pos_flutter/application/sync/projections/supplier_order_layout_store.dart';
import 'package:pos_flutter/data/repositories/drift_supplier_order_repository.dart';
import 'package:pos_flutter/domain/repositories/supplier_order_repository.dart';
import 'package:pos_flutter/presentation/pages/gestion_inventario/pedidos/supplier_order_layout_screen.dart';
import '../../../../support/product_supplier_harness.dart';
import '../../../../application/commands/proveedores/supplier_order_layout_test.dart'
    show seedLayout, layoutCommands, candidateIds;

void main() {
  for (final width in [320.0, 1024.0]) {
    testWidgets('$width: flechas, guardado y reapertura conservan el orden', (
      tester,
    ) async {
      final h = ProductSupplierHarness();
      final supplier = (await tester.runAsync(() => seedLayout(h)))!;
      final original = (await tester.runAsync(
        () => candidateIds(h, supplier),
      ))!;
      getIt.registerSingleton<SupplierOrderLayoutStore>(h.tracking.layouts);
      getIt.registerSingleton<SupplierOrderLayoutCommandService>(
        layoutCommands(h),
      );
      getIt.registerSingleton<SupplierOrderRepository>(
        DriftSupplierOrderRepository(h.db),
      );
      tester.view.physicalSize = Size(width, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(() async {
        await getIt.reset();
        await h.dispose();
        tester.view.resetPhysicalSize();
        tester.view.resetDevicePixelRatio();
      });
      Widget screen() => MaterialApp(
        home: SupplierOrderLayoutScreen(
          supplierId: supplier,
          supplierName: 'Principal',
        ),
      );
      await tester.pumpWidget(screen());
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<IconButton>(
              find.byKey(ValueKey('layout_up_${original.first}')),
            )
            .onPressed,
        isNull,
      );
      expect(
        tester
            .widget<IconButton>(
              find.byKey(ValueKey('layout_down_${original.last}')),
            )
            .onPressed,
        isNull,
      );
      await tester.tap(find.byKey(ValueKey('layout_down_${original.first}')));
      await tester.pumpAndSettle();
      expect((await tester.runAsync(() => candidateIds(h, supplier)))!, [
        original[1],
        original[0],
        original[2],
      ]);
      expect(
        tester.getTopLeft(find.text('Jugo')).dy,
        lessThan(tester.getTopLeft(find.text('Agua')).dy),
      );
      await tester.pumpWidget(const SizedBox());
      await tester.pumpWidget(screen());
      await tester.pumpAndSettle();
      expect(
        tester.getTopLeft(find.text('Jugo')).dy,
        lessThan(tester.getTopLeft(find.text('Agua')).dy),
      );
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      await tester.pumpAndSettle();
    });
  }
}
