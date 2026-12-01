import 'package:drift/drift.dart' hide isNull;
import 'package:drift/native.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/repositories/producto_repository_impl.dart';
import 'package:pos_flutter/domain/categorias/color_categoria.dart';
import 'package:pos_flutter/domain/inventario/inventory_unit_ids.dart';
import 'package:pos_flutter/domain/inventario/inventory_quantity_codec.dart';
import 'package:pos_flutter/application/sync/payloads/producto_creado_payload.dart';
import 'dart:async';

void main() {
  late AppDatabase db;
  late ProductoRepositoryImpl repository;

  setUp(() {
    db = AppDatabase.forTesting(NativeDatabase.memory());
    repository = ProductoRepositoryImpl(productoDao: ProductoDao(db));
  });

  tearDown(() async {
    await db.close();
  });

  test(
    'filtra por proveedores sin duplicar ni recortar variantes y reacciona a vínculos',
    () async {
      await _insertCategory(
        db,
        id: 'category',
        name: 'Bebidas',
        colorKey: 'blue',
      );
      for (final id in ['a', 'b']) {
        await db
            .into(db.suppliers)
            .insert(SuppliersCompanion.insert(id: id, name: id));
      }
      await _insertSimpleArticle(
        db,
        id: 'coffee',
        name: 'Café',
        categoryId: 'category',
      );
      await _insertSimpleArticle(db, id: 'tea', name: 'Té');
      await _insertSimpleArticle(db, id: 'other', name: 'Otro');
      await _insertVariant(
        db,
        id: 'extra',
        productId: 'coffee',
        price: 100,
        sortOrder: 1,
      );
      await _insertVariant(
        db,
        id: 'inactive',
        productId: 'other',
        price: 100,
        sortOrder: 1,
        active: false,
      );
      for (final pair in [
        ('variant-coffee', 'a'),
        ('variant-coffee', 'b'),
        ('variant-tea', 'b'),
        ('inactive', 'a'),
      ]) {
        await db
            .into(db.variantSuppliers)
            .insert(
              VariantSuppliersCompanion.insert(
                variantId: pair.$1,
                supplierId: pair.$2,
                quotedPriceMinor: 100,
                quotedAtMs: 1,
              ),
            );
      }
      final articles = await repository
          .watchArticulos(proveedorIds: {'a', 'b'})
          .first;
      expect(articles.map((a) => a.productoId), ['coffee', 'tea']);
      expect(articles.first.variantesActivas, hasLength(2));
      expect(
        await repository
            .watchArticulos(proveedorIds: {'a'}, busqueda: 'Té')
            .first,
        isEmpty,
      );
      expect(
        (await repository
                .watchArticulos(
                  proveedorIds: {'a', 'b'},
                  categoriaIds: {'category'},
                )
                .first)
            .single
            .productoId,
        'coffee',
      );
      expect(
        (await repository
                .watchArticulos(proveedorIds: {'b'}, incluirSinCategoria: true)
                .first)
            .single
            .productoId,
        'tea',
      );
      final queue = StreamIterator(
        repository.watchArticulos(proveedorIds: {'a'}),
      );
      expect(await queue.moveNext(), isTrue);
      expect(queue.current.single.productoId, 'coffee');
      await (db.delete(
        db.variantSuppliers,
      )..where((s) => s.supplierId.equals('a'))).go();
      expect(await queue.moveNext(), isTrue);
      expect(queue.current, isEmpty);
      await queue.cancel();
    },
  );

  test(
    'lee la fecha original sin usar ediciones ni confirmaciones posteriores',
    () async {
      await _insertSimpleArticle(db, id: 'coffee', name: 'Café');
      final created = DateTime.utc(2026, 9, 9, 10);
      await db
          .into(db.events)
          .insert(
            EventsCompanion.insert(
              eventId: 'created',
              aggregateType: ProductoCreadoPayload.aggregateType,
              aggregateId: 'coffee',
              eventType: ProductoCreadoPayload.eventType,
              deviceId: 'device',
              userId: 'user',
              createdAtLocal: created,
              createdAtServer: Value(created.add(const Duration(days: 1))),
              payload: '{}',
            ),
          );
      await (db.update(db.products)..where((p) => p.id.equals('coffee'))).write(
        const ProductsCompanion(
          createdEventId: Value('created'),
          lastEventId: Value('edited'),
        ),
      );
      await _insertSimpleArticle(db, id: 'legacy', name: 'Sin evento');

      final articles = await repository.watchArticulos().first;
      expect(articles.first.fechaCreacion!.isAtSameMomentAs(created), isTrue);
      expect(articles.last.fechaCreacion, isNull);
      expect(articles.first.variantesActivas, hasLength(1));
    },
  );

  test(
    'detalle carga todas las variantes activas del producto seleccionado',
    () async {
      await _insertProduct(db, id: 'selected', name: 'Café');
      await _insertProduct(db, id: 'other', name: 'Otro');
      await _insertVariant(
        db,
        id: 'large',
        productId: 'selected',
        price: 6075,
        standardCost: 2200,
        sortOrder: 1,
      );
      await _insertVariant(
        db,
        id: 'small',
        productId: 'selected',
        price: 4550,
        standardCost: 0,
        sortOrder: 0,
      );
      await _insertVariant(
        db,
        id: 'hidden',
        productId: 'selected',
        price: 1000,
        sortOrder: 2,
        active: false,
      );
      await _insertVariant(
        db,
        id: 'other-v',
        productId: 'other',
        price: 1000,
        sortOrder: 0,
      );
      final detail = await repository.obtenerDetalle('selected');
      expect(detail!.nombre, 'Café');
      expect(detail.variantes.map((v) => v.precioVentaMenor), [4550, 6075]);
      expect(detail.variantes.map((v) => v.costoEstandarMenor), [0, 2200]);
      expect(await repository.obtenerDetalle('missing'), isNull);
    },
  );

  test(
    'el detalle trae el código de barras como texto y null si no hay',
    () async {
      await _insertProduct(db, id: 'selected', name: 'Café');
      await _insertVariant(
        db,
        id: 'large',
        productId: 'selected',
        price: 6075,
        sortOrder: 0,
        // Cero inicial: llega desde SQLite, no se reconstruye como número.
        barcode: '012345678905',
      );
      await _insertVariant(
        db,
        id: 'small',
        productId: 'selected',
        price: 4550,
        sortOrder: 1,
      );

      final detail = await repository.obtenerDetalle('selected');

      expect(detail!.variantes.map((v) => v.codigoBarras), [
        '012345678905',
        null,
      ]);
    },
  );

  test(
    'agrupa un solo join, filtra activos y ordena productos y variantes',
    () async {
      await _insertCategory(
        db,
        id: 'category-drinks',
        name: 'Bebidas',
        colorKey: 'blue',
      );
      await _insertProduct(
        db,
        id: 'product-z',
        name: 'Beta',
        categoryId: 'category-drinks',
      );
      await _insertVariant(
        db,
        id: 'variant-z-2',
        productId: 'product-z',
        price: 5200,
        sortOrder: 2,
      );
      await _insertVariant(
        db,
        id: 'variant-z-0',
        productId: 'product-z',
        price: 5000,
        sortOrder: 0,
      );
      await _insertVariant(
        db,
        id: 'variant-z-1-inactive',
        productId: 'product-z',
        price: 5100,
        sortOrder: 1,
        active: false,
      );
      await _insertProduct(db, id: 'product-b', name: 'Alfa');
      await _insertVariant(
        db,
        id: 'variant-b',
        productId: 'product-b',
        price: 2500,
        sortOrder: 0,
      );
      await _insertProduct(db, id: 'product-a', name: 'Alfa');
      await _insertVariant(
        db,
        id: 'variant-a',
        productId: 'product-a',
        price: 2000,
        sortOrder: 0,
      );
      await _insertProduct(
        db,
        id: 'product-inactive',
        name: 'Oculto',
        active: false,
      );
      await _insertVariant(
        db,
        id: 'variant-inactive-product',
        productId: 'product-inactive',
        price: 1000,
        sortOrder: 0,
      );

      final articles = await repository.watchArticulos().first;

      expect(articles.map((article) => article.productoId), [
        'product-a',
        'product-b',
        'product-z',
      ]);
      final beta = articles.last;
      expect(beta.categoriaNombre, 'Bebidas');
      expect(beta.categoriaColor, ColorCategoria.blue);
      expect(beta.variantesActivas.map((variant) => variant.precioVentaMenor), [
        5000,
        5200,
      ]);
      expect(beta.variantesActivas.map((variant) => variant.varianteId), [
        'variant-z-0',
        'variant-z-2',
      ]);
      expect(
        beta.variantesActivas.every((variant) => variant.nombre == null),
        isTrue,
      );
    },
  );

  test(
    'combina búsqueda con categorías mediante AND y alternativas con OR',
    () async {
      for (final id in ['category-1', 'category-2', 'category-3']) {
        await _insertCategory(db, id: id, name: id, colorKey: 'neutral');
      }
      await _insertSimpleArticle(
        db,
        id: 'coffee-1',
        name: 'Café americano',
        categoryId: 'category-1',
      );
      await _insertSimpleArticle(
        db,
        id: 'tea-2',
        name: 'Té verde',
        categoryId: 'category-2',
      );
      await _insertSimpleArticle(db, id: 'coffee-none', name: 'Café de olla');
      await _insertSimpleArticle(
        db,
        id: 'cake-3',
        name: 'Pastel',
        categoryId: 'category-3',
      );

      final alternatives = await repository
          .watchArticulos(
            categoriaIds: const {'category-1', 'category-2'},
            incluirSinCategoria: true,
          )
          .first;
      expect(alternatives.map((article) => article.productoId).toSet(), {
        'coffee-1',
        'tea-2',
        'coffee-none',
      });

      final intersection = await repository
          .watchArticulos(
            busqueda: '  CAFÉ ',
            categoriaIds: const {'category-1', 'category-2'},
            incluirSinCategoria: true,
          )
          .first;
      expect(intersection.map((article) => article.productoId).toSet(), {
        'coffee-1',
        'coffee-none',
      });
    },
  );

  test('trata comodines de LIKE como texto de búsqueda literal', () async {
    await _insertSimpleArticle(db, id: 'percent', name: 'Descuento 10%');
    await _insertSimpleArticle(db, id: 'plain', name: 'Descuento normal');

    final articles = await repository.watchArticulos(busqueda: '%').first;

    expect(articles.map((article) => article.productoId), ['percent']);
  });

  test('obtiene productos activos e inactivos sin contar variantes', () async {
    await _insertCategory(
      db,
      id: 'category-count',
      name: 'Conteo',
      colorKey: 'amber',
    );
    await _insertProduct(
      db,
      id: 'product-active',
      name: 'Activo',
      categoryId: 'category-count',
    );
    await _insertProduct(
      db,
      id: 'product-inactive',
      name: 'Inactivo',
      categoryId: 'category-count',
      active: false,
    );
    await _insertVariant(
      db,
      id: 'variant-1',
      productId: 'product-active',
      price: 1000,
      sortOrder: 0,
    );
    await _insertVariant(
      db,
      id: 'variant-2',
      productId: 'product-active',
      price: 2000,
      sortOrder: 1,
    );

    final linked = await repository.obtenerArticulosPorCategoria(
      'category-count',
    );
    expect(linked.map((article) => article.productoId), [
      'product-active',
      'product-inactive',
    ]);
    expect(linked.map((article) => article.activo), [true, false]);
  });

  test('emite automáticamente después de un commit local', () async {
    final expectation = expectLater(
      repository.watchArticulos(),
      emitsInOrder([
        isEmpty,
        predicate<List<Object?>>((items) => items.length == 1),
      ]),
    );
    await Future<void>.delayed(Duration.zero);

    await db.transaction(() async {
      await _insertProduct(db, id: 'product-new', name: 'Nuevo');
      await _insertVariant(
        db,
        id: 'variant-new',
        productId: 'product-new',
        price: 3200,
        sortOrder: 0,
      );
    });

    await expectation;
  });

  test('mapea nombres y costos reales de las variantes', () async {
    await _insertProduct(db, id: 'named-product', name: 'Café');
    await _insertVariant(
      db,
      id: 'named-variant',
      productId: 'named-product',
      name: 'Grande',
      nameKey: 'grande',
      price: 1000,
      standardCost: 200,
      sortOrder: 0,
    );

    final articles = await repository.watchArticulos().first;
    final variant = articles.single.variantesActivas.single;
    expect(variant.nombre, 'Grande');
    expect(variant.costoEstandarMenor, 200);
  });

  test(
    'buscar una variante conserva todas las opciones activas del producto',
    () async {
      await _insertProduct(db, id: 'coffee', name: 'Café');
      await _insertVariant(
        db,
        id: 'small',
        productId: 'coffee',
        price: 1000,
        sortOrder: 0,
        name: 'Chica',
        nameKey: 'chica',
      );
      await _insertVariant(
        db,
        id: 'large',
        productId: 'coffee',
        price: 2000,
        sortOrder: 1,
        name: 'Grande',
        nameKey: 'grande',
      );
      await _insertVariant(
        db,
        id: 'hidden',
        productId: 'coffee',
        price: 3000,
        sortOrder: 2,
        name: 'Oculta',
        nameKey: 'oculta',
        active: false,
      );
      final articles = await repository
          .watchArticulos(busqueda: 'Grande')
          .first;
      expect(articles.single.variantesActivas.map((v) => v.varianteId), [
        'small',
        'large',
      ]);
      expect(
        await repository.watchArticulos(busqueda: 'Oculta').first,
        isEmpty,
      );
    },
  );

  test(
    'mapea unidades y seguimiento y emite cambios de saldo y unidad',
    () async {
      await _insertProduct(db, id: 'flour', name: 'Harina');
      await (db.update(db.products)..where((p) => p.id.equals('flour'))).write(
        const ProductsCompanion(
          saleMode: Value('measured'),
          saleUnitId: Value(InventoryUnitIds.kilogram),
          priceReferenceQuantityAtomic: Value(1000),
        ),
      );
      await db
          .into(db.inventoryItems)
          .insert(
            InventoryItemsCompanion.insert(
              id: 'stock',
              defaultUnitId: InventoryUnitIds.gram,
              name: 'Harina',
            ),
          );
      await db
          .into(db.inventoryBalances)
          .insert(
            InventoryBalancesCompanion.insert(
              inventoryItemId: 'stock',
              quantityOnHandAtomic: 2500,
              quantityAvailableAtomic: 2500,
              lastEventId: 'initial',
            ),
          );
      await _insertVariant(
        db,
        id: 'tracked',
        productId: 'flour',
        price: 15400,
        sortOrder: 0,
      );
      await (db.update(
        db.productVariants,
      )..where((v) => v.id.equals('tracked'))).write(
        const ProductVariantsCompanion(inventoryItemId: Value('stock')),
      );
      await _insertVariant(
        db,
        id: 'untracked',
        productId: 'flour',
        price: 8000,
        sortOrder: 1,
      );

      final queue = StreamIterator(repository.watchArticulos());
      addTearDown(queue.cancel);
      expect(await queue.moveNext(), isTrue);
      final article = queue.current.single;
      expect(article.unidadVenta!.simbolo, 'kg');
      expect(article.cantidadReferenciaPrecioAtomica, 1000);
      expect(
        const InventoryQuantityCodec().formatAtomic(
          article.cantidadReferenciaPrecioAtomica!,
          article.unidadVenta!,
        ),
        '1',
      );
      final stock = article.variantesActivas.first.inventario!;
      expect(stock.existenciaAtomica, 2500);
      expect(stock.unidadPredeterminada.simbolo, 'g');
      expect(article.variantesActivas.last.inventario, isNull);

      await (db.update(
        db.inventoryBalances,
      )..where((b) => b.inventoryItemId.equals('stock'))).write(
        const InventoryBalancesCompanion(
          quantityOnHandAtomic: Value(0),
          quantityAvailableAtomic: Value(0),
        ),
      );
      expect(await queue.moveNext(), isTrue);
      expect(
        queue
            .current
            .single
            .variantesActivas
            .first
            .inventario!
            .existenciaAtomica,
        0,
      );

      await (db.update(
        db.inventoryItems,
      )..where((i) => i.id.equals('stock'))).write(
        const InventoryItemsCompanion(
          defaultUnitId: Value(InventoryUnitIds.kilogram),
        ),
      );
      expect(await queue.moveNext(), isTrue);
      expect(
        queue
            .current
            .single
            .variantesActivas
            .first
            .inventario!
            .unidadPredeterminada
            .simbolo,
        'kg',
      );

      await (db.update(db.units)
            ..where((u) => u.unitId.equals(InventoryUnitIds.kilogram)))
          .write(const UnitsCompanion(symbol: Value('KG')));
      expect(await queue.moveNext(), isTrue);
      expect(queue.current.single.unidadVenta!.simbolo, 'KG');
    },
  );

  test('una proyección activa sin variantes produce error', () async {
    await _insertProduct(db, id: 'invalid-product', name: 'Inválido');

    await expectLater(
      repository.watchArticulos(),
      emitsError(isA<StateError>()),
    );
  });

  test('cuenta solo variantes activas de productos activos', () async {
    await _insertProduct(db, id: 'coffee', name: 'Café');
    await _insertVariant(
      db,
      id: 'coffee-small',
      productId: 'coffee',
      price: 4550,
      sortOrder: 0,
    );
    await _insertVariant(
      db,
      id: 'coffee-large',
      productId: 'coffee',
      price: 6075,
      sortOrder: 1,
    );
    await _insertVariant(
      db,
      id: 'coffee-hidden',
      productId: 'coffee',
      price: 1000,
      sortOrder: 2,
      active: false,
    );
    await _insertProduct(db, id: 'retired', name: 'Retirado', active: false);
    await _insertVariant(
      db,
      id: 'retired-variant',
      productId: 'retired',
      price: 1000,
      sortOrder: 0,
    );

    expect(await repository.watchVariantesActivasCount().first, 2);
  });

  test('el conteo de variantes emite cuando el catalogo cambia', () async {
    final expectation = expectLater(
      repository.watchVariantesActivasCount(),
      emitsInOrder([0, 1, 0]),
    );
    await Future<void>.delayed(Duration.zero);

    await db.transaction(() async {
      await _insertProduct(db, id: 'coffee', name: 'Café');
      await _insertVariant(
        db,
        id: 'coffee-small',
        productId: 'coffee',
        price: 4550,
        sortOrder: 0,
      );
    });

    await (db.delete(
      db.productVariants,
    )..where((v) => v.id.equals('coffee-small'))).go();

    await expectation;
  });
}

Future<void> _insertCategory(
  AppDatabase db, {
  required String id,
  required String name,
  required String colorKey,
}) {
  return db
      .into(db.categories)
      .insert(
        CategoriesCompanion.insert(
          id: id,
          name: name,
          colorKey: Value(colorKey),
          sortOrder: 0,
        ),
      );
}

Future<void> _insertProduct(
  AppDatabase db, {
  required String id,
  required String name,
  String? categoryId,
  bool active = true,
}) {
  return db
      .into(db.products)
      .insert(
        ProductsCompanion.insert(
          id: id,
          name: name,
          categoryId: Value(categoryId),
          active: Value(active),
        ),
      );
}

Future<void> _insertVariant(
  AppDatabase db, {
  required String id,
  required String productId,
  required int price,
  String? name,
  String? nameKey,
  int? standardCost,
  String? barcode,
  required int sortOrder,
  bool active = true,
}) {
  return db
      .into(db.productVariants)
      .insert(
        ProductVariantsCompanion.insert(
          id: id,
          productId: productId,
          name: Value(name),
          nameKey: Value(nameKey),
          barcode: Value(barcode),
          barcodeSource: Value(barcode == null ? null : 'unknown'),
          salePriceMinor: price,
          standardCostMinor: Value(standardCost),
          sortOrder: sortOrder,
          active: Value(active),
        ),
      );
}

Future<void> _insertSimpleArticle(
  AppDatabase db, {
  required String id,
  required String name,
  String? categoryId,
}) {
  return db.transaction(() async {
    await _insertProduct(db, id: id, name: name, categoryId: categoryId);
    await _insertVariant(
      db,
      id: 'variant-$id',
      productId: id,
      price: 1000,
      sortOrder: 0,
    );
  });
}
