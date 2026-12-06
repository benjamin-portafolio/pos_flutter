import 'package:drift/drift.dart' hide Column, isNull, isNotNull;
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/commands/ventas/venta_borrador_command_service.dart';
import 'package:pos_flutter/data/repositories/unidad_inventario_repository_impl.dart';
import 'package:pos_flutter/application/sync/payloads/producto_agregado_borrador_payload.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/repositories/categoria_repository_impl.dart';
import 'package:pos_flutter/data/repositories/producto_repository_impl.dart';
import 'package:pos_flutter/data/repositories/sale_draft_repository_impl.dart';
import 'package:pos_flutter/presentation/pages/articulos/articles_screen.dart';

import '../../../support/quotation_harness.dart';

void main() {
  for (final mode in AppMode.values) {
    testWidgets(
      'categorías agrega piezas y cantidad medida a la misma venta ${mode.name}',
      (tester) async {
        final harness = QuotationHarness(mode: mode);
        try {
          await harness.seed();
          const categoryId = '00000000-0000-4000-8000-000000000009';
          await harness.db
              .into(harness.db.categories)
              .insert(
                CategoriesCompanion.insert(
                  id: categoryId,
                  name: 'Alimentos',
                  sortOrder: 0,
                ),
              );
          await harness.db
              .update(harness.db.products)
              .write(const ProductsCompanion(categoryId: Value(categoryId)));
          final drafts = SaleDraftRepositoryImpl(
            saleDao: harness.db.saleDao,
            userId: harness.context.userId,
            deviceId: harness.context.deviceId,
          );
          final commands = VentaBorradorCommandService(
            store: harness.db.saleDao,
            products: harness.products,
            units: UnidadInventarioRepositoryImpl(unitDao: harness.db.unitDao),
            events: harness.events,
            context: harness.context,
            drafts: drafts,
          );
          final selectedSale = await commands.prepararCaptura(
            QuotationHarness.directId,
          );
          drafts.selectDraft(selectedSale.saleId);
          await tester.pumpWidget(
            MaterialApp(
              home: Scaffold(
                body: ArticlesScreen(
                  categoriaRepository: CategoriaRepositoryImpl(
                    categoriaDao: harness.db.categoriaDao,
                  ),
                  productoRepository: ProductoRepositoryImpl(
                    productoDao: harness.db.productoDao,
                  ),
                  saleDraftRepository: drafts,
                  ventaBorradorCommandService: commands,
                  onOpenCaja: () {},
                ),
              ),
            ),
          );
          await tester.pumpAndSettle();
          await tester.tap(find.byTooltip('Mostrar variantes de Alimentos'));
          await tester.pumpAndSettle();
          final direct = find.byKey(const ValueKey(QuotationHarness.directId));
          final measured = find.byKey(
            const ValueKey(QuotationHarness.measuredId),
          );
          await tester.tap(direct);
          await tester.pumpAndSettle();
          await tester.tap(direct);
          await tester.pumpAndSettle();
          expect(find.text('×2'), findsOneWidget);
          expect(find.text('Ir a caja (1 artículo)'), findsOneWidget);

          await tester.tap(measured);
          await tester.pumpAndSettle();
          await tester.tap(find.text('Cancelar'));
          await tester.pumpAndSettle();
          var draft = (await tester.runAsync(
            () async => (await drafts.watchCurrentDraft().first)!,
          ))!;
          expect(draft.items, hasLength(1));
          expect(draft.items.single.quantity, 2);

          await tester.tap(measured);
          await tester.pumpAndSettle();
          await tester.enterText(
            find.byKey(const ValueKey('sale-measured-quantity')),
            '0.5',
          );
          await tester.pumpAndSettle();
          await tester.tap(find.text('Agregar'));
          await tester.pumpAndSettle();
          draft = (await tester.runAsync(
            () async => (await drafts.watchCurrentDraft().first)!,
          ))!;
          expect(draft.id, selectedSale.saleId);
          expect(draft.items, hasLength(2));
          expect(
            draft.items
                .singleWhere(
                  (item) => item.variantId == QuotationHarness.measuredId,
                )
                .measuredQuantityAtomic,
            500,
          );
          expect(find.text('Ir a caja (2 artículos)'), findsOneWidget);
          final events = await harness.db.select(harness.db.events).get();
          final added = events.where(
            (event) =>
                event.eventType == ProductoAgregadoBorradorPayload.eventType,
          );
          expect(added, hasLength(3));
          expect(
            added.every((event) => event.deliveryStatus == 'not_required'),
            isTrue,
          );
          final refs = await harness.db.select(harness.db.eventRefs).get();
          expect(refs.isEmpty, mode == AppMode.standalone);
          expect(
            await harness.db.select(harness.db.inventoryMovements).get(),
            isEmpty,
          );
          expect(tester.takeException(), isNull);
        } finally {
          await tester.pumpWidget(const SizedBox.shrink());
          await tester.pump(const Duration(milliseconds: 1));
          await tester.runAsync(harness.dispose);
        }
      },
    );
  }
}
