import '../../../domain/articulos/barcode_source.dart';
import '../../../application/sync/projections/replenishment_projection_store.dart';
import '../../../application/sync/payloads/supplier_replenishment_patch.dart';
import 'dart:convert';
import '../../../application/sync/payloads/producto_actualizado_payload.dart';
import '../../../application/sync/payloads/producto_proveedor_precio.dart';
import '../../../application/sync/payloads/producto_proveedor_dependencia.dart';
import '../../../application/sync/projections/producto_proveedores_projection_store.dart';
import '../../../domain/inventario/inventory_consumption_configuration.dart';
import 'package:drift/drift.dart';

import '../../../application/sync/projections/producto_projection_store.dart';
import '../../../domain/articulos/sale_configuration.dart';
import 'app_database.dart' as drift;
import '../../../application/sync/payloads/producto_creado_payload.dart';
import '../../../application/sync/models/sync_event.dart';

class DriftProductoProjectionStore
    implements
        ProductoProjectionStore,
        ProductoProveedoresProjectionStore,
        ReplenishmentProjectionStore {
  DriftProductoProjectionStore({required drift.ProductoDao productoDao})
    : _productoDao = productoDao;

  final drift.ProductoDao _productoDao;

  Future<void> _creditRemoteIssue(
    String? code,
    String? source,
    String id,
    int? sequence,
    int? generatedAtMs,
  ) async {
    if (code == null || sequence == null) return;
    await _productoDao.attachedDatabase.customStatement(
      'INSERT OR IGNORE INTO barcode_local_claims VALUES(?,?)',
      [code, id],
    );
    if (source != 'generated') return;
    await _productoDao.attachedDatabase.customStatement(
      'INSERT OR IGNORE INTO barcode_local_issues(barcode,installation_id,first_variant_id,generated_at_ms) VALUES(?,?,?,?)',
      [code, 'synced', id, generatedAtMs],
    );
  }

  @override
  Future<String> consumptionConfigurationKey(String variantId) async {
    final v = await _productoDao.obtenerVariantePorId(variantId);
    if (v == null) throw StateError('Variante inexistente.');
    final recipe = await _productoDao.obtenerComponentesRecetaPorVariante(
      variantId,
    );
    recipe.sort((a, b) => a.inventoryItemId.compareTo(b.inventoryItemId));
    return InventoryConsumptionConfiguration(
      directItemId: v.inventoryItemId,
      components: [
        for (final c in recipe)
          (itemId: c.inventoryItemId, quantityAtomic: c.quantityAtomic),
      ],
    ).toKey();
  }

  @override
  Future<ProductoCreadoPayload> snapshot(String productId) async {
    final product = await findProductById(productId);
    if (product == null || !product.active) {
      throw StateError('El artículo no existe.');
    }
    final variants = await findVariantsByProductId(productId);
    final values = <ProductoCreadoVariante>[];
    final suppliersByVariant = await supplierSets(productId);
    for (final variant in variants.where((v) => v.active)) {
      final recipe = await _productoDao.obtenerComponentesRecetaPorVariante(
        variant.id,
      );
      values.add(
        ProductoCreadoVariante.create(
          id: variant.id,
          nombre: variant.nombre,
          precioVentaMenor: variant.precioVentaMenor,
          costoEstandarMenor: variant.costoEstandarMenor,
          codigoBarras: variant.codigoBarras,
          barcodeSource: variant.barcodeSource,
          barcodeGeneratedAtMs: variant.barcodeGeneratedAtMs,
          inventoryItemId: variant.inventoryItemId,
          replenishment: variant.replenishment,
          minimumStockAtomic: variant.minimumStockAtomic,
          offerPriceMinor: variant.offerPriceMinor,
          knowsOfferPrice: variant.knowsOfferPrice,
          knowsMinimumStock: variant.knowsMinimumStock,
          orden: variant.orden,
          proveedores: suppliersByVariant?[variant.id],
          componentesReceta: recipe
              .map(
                (c) => ProductoCreadoComponenteReceta.create(
                  inventoryItemId: c.inventoryItemId,
                  quantityAtomic: c.quantityAtomic,
                ),
              )
              .toList(),
        ),
      );
    }
    return ProductoCreadoPayload.create(
      nombre: product.nombre,
      categoriaId: product.categoriaId,
      saleConfiguration: product.saleConfiguration,
      variantes: values,
      dependenciasProveedores: {
        for (final v in values)
          for (final s in v.proveedores ?? <ProductoProveedorPrecio>[])
            s.supplierId,
      }.map((id) => ProductoProveedorDependencia(refId: id)).toList(),
      dependenciasInventario: {
        for (final v in values) ...[
          if (v.inventoryItemId != null) v.inventoryItemId!,
          ...v.componentesReceta.map((c) => c.inventoryItemId),
        ],
      }.map((id) => ProductoCreadoInventarioDependencia(refId: id)).toList(),
    );
  }

  /// El evento que produjo la proyección acredita presencia incluso para null.
  /// No recorrer intentos rechazados ni depender de event_refs en standalone.
  static bool minimumStockKnownFromEvent(drift.EventRecord? event) {
    if (event == null) return false;
    final json = Map<String, Object?>.from(jsonDecode(event.payload) as Map);
    return switch (event.eventType) {
      ProductoCreadoPayload.eventType =>
        ProductoCreadoPayload.knowsMinimumStockJson(json),
      ProductoActualizadoPayload.eventType =>
        ProductoActualizadoPayload.knowsMinimumStock(json),
      _ => false,
    };
  }

  static bool offerPriceKnownFromEvent(drift.EventRecord? event) {
    if (event == null) return false;
    final json = Map<String, Object?>.from(jsonDecode(event.payload) as Map);
    final state = event.eventType == ProductoActualizadoPayload.eventType
        ? (json['after'] ?? json['before'])
        : json;
    return state is Map &&
        ProductoCreadoPayload.knowsOfferPriceJson(
          Map<String, Object?>.from(state),
        );
  }

  Future<bool> knowsOfferPrice(String productId) async {
    final product = await _productoDao.obtenerProductoPorId(productId);
    final base = product?.lastEventId == null
        ? null
        : await _productoDao.attachedDatabase.eventDao.obtenerEventoPorId(
            product!.lastEventId!,
          );
    final json = base == null
        ? null
        : Map<String, Object?>.from(jsonDecode(base.payload) as Map);
    final state =
        base?.eventType == ProductoActualizadoPayload.eventType && json != null
        ? (json['after'] ?? json['before'])
        : json;
    return (state is Map &&
            ProductoCreadoPayload.knowsOfferPriceJson(
              Map<String, Object?>.from(state),
            )) ||
        (await _productoDao.obtenerVariantesPorProducto(
          productId,
        )).any((v) => v.offerPriceMinor != null);
  }

  Future<bool> knowsMinimumStock(String productId) async {
    final product = await _productoDao.obtenerProductoPorId(productId);
    final base = product?.lastEventId == null
        ? null
        : await _productoDao.attachedDatabase.eventDao.obtenerEventoPorId(
            product!.lastEventId!,
          );
    // Un valor físico es conocimiento aunque falte metadata histórica. Nunca
    // autoriza a un escritor legado a borrar silenciosamente ese valor.
    return minimumStockKnownFromEvent(base) ||
        (await _productoDao.obtenerVariantesPorProducto(
          productId,
        )).any((v) => v.minimumStockAtomic != null);
  }

  /// Lectura de relaciones sin reconstruir/validar todo el producto histórico.
  /// null conserva desconocimiento legado; un mapa conocido incluye todos los
  /// conjuntos activos, incluso vacíos. No depende de event_refs ni del reloj.
  Future<Map<String, List<ProductoProveedorPrecio>>?> supplierSets(
    String productId,
  ) async {
    var known = false;
    for (final row in await _productoDao.eventosEstadoProveedores(
      productId,
      aggregateType: ProductoCreadoPayload.aggregateType,
    )) {
      final json = Map<String, Object?>.from(jsonDecode(row.payload) as Map);
      known |= switch (row.eventType) {
        ProductoCreadoPayload.eventType => ProductoCreadoPayload.knowsSuppliers(
          json,
        ),
        ProductoActualizadoPayload.eventType =>
          ProductoActualizadoPayload.knowsSuppliers(json),
        _ => false,
      };
    }
    final sets = <String, List<ProductoProveedorPrecio>>{};
    for (final variant in (await _productoDao.obtenerVariantesPorProducto(
      productId,
    )).where((v) => v.active)) {
      final rows = await _productoDao.obtenerProveedoresPorVariante(variant.id);
      sets[variant.id] = ProductoProveedorPrecio.validate([
        for (final s in rows)
          ProductoProveedorPrecio(
            supplierId: s.supplierId,
            quotedPriceMinor: s.quotedPriceMinor,
            quotedAtMs: s.quotedAtMs,
          ),
      ])!;
      known |= rows.isNotEmpty;
    }
    return known ? Map.unmodifiable(sets) : null;
  }

  @override
  Future<void> applyUpdate(
    SyncEvent event,
    ProductoCreadoPayload state, {
    bool restore = false,
    bool deleteProduct = false,
    String? baseEventId,
  }) async {
    if (restore &&
        await _productoDao.restaurarRespaldoActualizacion(
          event.eventId,
          baseEventId!,
        )) {
      return;
    }
    final product = await findProductById(event.aggregateId);
    if (product == null) {
      if (restore) return;
      throw StateError('El artículo no existe.');
    }
    if (restore && product.lastEventId != event.eventId) return;
    if (product.saleConfiguration != state.saleConfiguration) {
      throw StateError('No se puede cambiar la forma de venta.');
    }
    final previousVariants = await findVariantsByProductId(product.id);
    final keptIds = deleteProduct
        ? <String>{}
        : state.variantes.map((v) => v.id).toSet();
    final removed = previousVariants
        .where((v) => v.active && !keptIds.contains(v.id))
        .toList();
    if (!restore &&
        event.deliveryStatus == 'pending' &&
        event.serverSequence == null) {
      await _productoDao.guardarRespaldoActualizacion(
        event.eventId,
        product.id,
      );
    }
    if (deleteProduct) {
      await _productoDao.desactivarProductoHistorico(
        product.id,
        event.eventId,
        event.baseVersion! + 1,
        event.serverSequence,
      );
      return;
    }
    final version = restore ? event.baseVersion! : event.baseVersion! + 1;
    final lastEventId = restore ? baseEventId! : event.eventId;
    final sequence = restore
        ? product.lastServerSequence
        : event.serverSequence ?? product.lastServerSequence;
    await updateProduct(
      ProductoProjection(
        id: product.id,
        nombre: state.nombre,
        categoriaId: state.categoriaId,
        saleConfiguration: product.saleConfiguration,
        active: true,
        version: version,
        createdEventId: product.createdEventId,
        lastEventId: lastEventId,
        lastServerSequence: sequence,
      ),
    );
    if (restore) {
      await _productoDao.eliminarVariantesAgregadas(product.id, event.eventId);
    }
    for (final v in removed) {
      await _productoDao.actualizarVariante(
        v.id,
        drift.ProductVariantsCompanion(
          active: const Value(false),
          version: Value(version),
          lastEventId: Value(lastEventId),
          lastServerSequence: Value(sequence),
        ),
      );
    }
    await _productoDao.prepararActualizacionVariantes(product.id, keptIds);
    for (final v in state.variantes) {
      await _creditRemoteIssue(
        v.codigoBarras,
        v.barcodeSource,
        v.id,
        event.serverSequence,
        v.barcodeGeneratedAtMs,
      );
      final existing = await findVariantById(v.id);
      if (existing == null) {
        await insertVariant(
          ProductoVarianteProjection(
            id: v.id,
            productoId: product.id,
            nombre: v.nombre,
            nameKey: v.nameKey,
            codigoBarras: v.codigoBarras,
            barcodeSource: v.barcodeSource,
            barcodeGeneratedAtMs: v.barcodeGeneratedAtMs,
            precioVentaMenor: v.precioVentaMenor,
            costoEstandarMenor: v.costoEstandarMenor,
            inventoryItemId: v.inventoryItemId,
            replenishment: v.replenishment,
            minimumStockAtomic: v.minimumStockAtomic,
            offerPriceMinor: v.offerPriceMinor,
            knowsOfferPrice: v.knowsOfferPrice,
            knowsMinimumStock: v.knowsMinimumStock,
            orden: v.orden,
            active: true,
            version: version,
            createdEventId: event.eventId,
            lastEventId: lastEventId,
            lastServerSequence: sequence,
          ),
        );
      } else {
        if (existing.productoId != product.id) {
          throw StateError('La variante pertenece a otro artículo.');
        }
        await _productoDao.actualizarVariante(
          v.id,
          drift.ProductVariantsCompanion(
            active: const Value(true),
            name: Value(v.nombre),
            nameKey: Value(v.nameKey),
            barcode: Value(v.codigoBarras),
            barcodeSource: Value(v.barcodeSource),
            barcodeGeneratedAtMs: Value(v.barcodeGeneratedAtMs),
            salePriceMinor: Value(v.precioVentaMenor),
            standardCostMinor: Value(v.costoEstandarMenor),
            inventoryItemId: Value(v.inventoryItemId),
            minimumStockAtomic: Value(v.minimumStockAtomic),
            offerPriceMinor: Value(v.offerPriceMinor),
            sortOrder: Value(v.orden),
            version: Value(version),
            lastEventId: Value(lastEventId),
            lastServerSequence: Value(sequence),
          ),
        );
      }
      if (v.replenishment.hasSupplier) {
        await applyReplenishment(
          v.id,
          SupplierReplenishmentPatch.fromJson({'current_supplier_id': null}),
        );
      }
      if (v.proveedores case final suppliers?) {
        await replaceVariantSuppliers(v.id, suppliers);
      }
      await applyReplenishment(v.id, v.replenishment);
      for (final c in v.componentesReceta) {
        await insertRecipeComponent(
          ProductoRecetaComponenteProjection(
            varianteId: v.id,
            inventoryItemId: c.inventoryItemId,
            quantityAtomic: c.quantityAtomic,
          ),
        );
      }
    }
  }

  @override
  Future<ProductoProjection?> findProductById(String id) async {
    final row = await _productoDao.obtenerProductoPorId(id);
    return row == null ? null : _productFromRow(row);
  }

  @override
  Future<ProductoVarianteProjection?> findVariantById(String id) async {
    final row = await _productoDao.obtenerVariantePorId(id);
    return row == null
        ? null
        : _variantFromRow(
            row,
            await knowsMinimumStock(row.productId),
            await knowsOfferPrice(row.productId),
          );
  }

  @override
  Future<ProductoVarianteProjection?> findVariantByInventoryItemId(
    String inventoryItemId,
  ) async {
    final row = await _productoDao.obtenerVariantePorInventoryItemId(
      inventoryItemId,
    );
    return row == null
        ? null
        : _variantFromRow(
            row,
            await knowsMinimumStock(row.productId),
            await knowsOfferPrice(row.productId),
          );
  }

  @override
  Future<List<ProductoVarianteProjection>> findVariantsByProductId(
    String productId,
  ) async {
    final rows = await _productoDao.obtenerVariantesPorProducto(productId);
    final known = await knowsMinimumStock(productId);
    final offerKnown = await knowsOfferPrice(productId);
    return rows
        .map((row) => _variantFromRow(row, known, offerKnown))
        .toList(growable: false);
  }

  @override
  Future<List<ProductoProjection>> findProductsByCategoryId(
    String categoryId,
  ) async {
    final rows = await _productoDao.obtenerProductosPorCategoria(categoryId);
    return rows.map(_productFromRow).toList(growable: false);
  }

  @override
  Future<void> insertProduct(ProductoProjection projection) async {
    await _productoDao.insertarProducto(
      drift.ProductsCompanion.insert(
        id: projection.id,
        name: projection.nombre,
        categoryId: Value(projection.categoriaId),
        saleMode: Value(projection.saleConfiguration.mode.code),
        saleUnitId: Value(projection.saleConfiguration.saleUnitId),
        priceReferenceQuantityAtomic: Value(
          projection.saleConfiguration.priceReferenceQuantityAtomic,
        ),
        active: Value(projection.active),
        version: Value(projection.version),
        createdEventId: Value(projection.createdEventId),
        lastEventId: Value(projection.lastEventId),
        lastServerSequence: Value(projection.lastServerSequence),
      ),
    );
  }

  @override
  Future<void> insertVariant(ProductoVarianteProjection projection) async {
    await _creditRemoteIssue(
      projection.codigoBarras,
      projection.barcodeSource,
      projection.id,
      projection.lastServerSequence,
      projection.barcodeGeneratedAtMs,
    );
    await _productoDao.insertarVariante(
      drift.ProductVariantsCompanion.insert(
        id: projection.id,
        productId: projection.productoId,
        name: Value(projection.nombre),
        nameKey: Value(projection.nameKey),
        barcode: Value(projection.codigoBarras),
        barcodeGeneratedAtMs: Value(projection.barcodeGeneratedAtMs),
        barcodeSource: Value(
          normalizeBarcodeSource(
            projection.codigoBarras,
            projection.barcodeSource,
          ),
        ),
        salePriceMinor: projection.precioVentaMenor,
        standardCostMinor: Value(projection.costoEstandarMenor),
        inventoryItemId: Value(projection.inventoryItemId),
        minimumStockAtomic: Value(projection.minimumStockAtomic),
        offerPriceMinor: Value(projection.offerPriceMinor),
        sortOrder: projection.orden,
        active: Value(projection.active),
        version: Value(projection.version),
        createdEventId: Value(projection.createdEventId),
        lastEventId: Value(projection.lastEventId),
        lastServerSequence: Value(projection.lastServerSequence),
      ),
    );
  }

  @override
  Future<void> replaceVariantSuppliers(
    String variantId,
    List<ProductoProveedorPrecio> suppliers,
  ) => _productoDao.reemplazarProveedoresVariante(variantId, [
    for (final s in suppliers)
      drift.VariantSuppliersCompanion.insert(
        variantId: variantId,
        supplierId: s.supplierId,
        quotedPriceMinor: s.quotedPriceMinor,
        quotedAtMs: s.quotedAtMs,
      ),
  ]);

  @override
  Future<void> applyReplenishment(
    String variantId,
    SupplierReplenishmentPatch patch,
  ) async {
    if (!patch.hasSupplier && !patch.hasTarget) return;
    await _productoDao.actualizarVariante(
      variantId,
      drift.ProductVariantsCompanion(
        currentSupplierId: patch.hasSupplier
            ? Value(patch.supplierId)
            : const Value.absent(),
        targetStockAtomic: patch.hasTarget
            ? Value(patch.targetAtomic)
            : const Value.absent(),
      ),
    );
  }

  @override
  Future<void> insertRecipeComponent(
    ProductoRecetaComponenteProjection projection,
  ) async {
    await _productoDao.insertarComponenteReceta(
      drift.RecipeComponentsCompanion.insert(
        variantId: projection.varianteId,
        inventoryItemId: projection.inventoryItemId,
        quantityAtomic: projection.quantityAtomic,
      ),
    );
  }

  @override
  Future<void> updateProduct(ProductoProjection projection) async {
    await _productoDao.actualizarProducto(
      projection.id,
      drift.ProductsCompanion(
        name: Value(projection.nombre),
        categoryId: Value(projection.categoriaId),
        saleMode: Value(projection.saleConfiguration.mode.code),
        saleUnitId: Value(projection.saleConfiguration.saleUnitId),
        priceReferenceQuantityAtomic: Value(
          projection.saleConfiguration.priceReferenceQuantityAtomic,
        ),
        active: Value(projection.active),
        version: Value(projection.version),
        createdEventId: Value(projection.createdEventId),
        lastEventId: Value(projection.lastEventId),
        lastServerSequence: Value(projection.lastServerSequence),
      ),
    );
  }

  @override
  Future<void> advanceLastServerSequence(String productId, int serverSequence) {
    return _productoDao.avanzarLastServerSequence(productId, serverSequence);
  }

  @override
  Future<void> advanceProductLastServerSequence(
    String productId,
    int serverSequence,
  ) {
    return _productoDao.avanzarLastServerSequenceProducto(
      productId,
      serverSequence,
    );
  }

  @override
  Future<void> deleteProductById(String id) {
    return _productoDao.eliminarProductoPorId(id);
  }

  @override
  Future<void> deleteCreatedByEvent(String eventId) {
    return _productoDao.eliminarProductoCreadoPorEvento(eventId);
  }

  ProductoProjection _productFromRow(drift.ProductRow row) {
    return ProductoProjection(
      id: row.id,
      nombre: row.name,
      categoriaId: row.categoryId,
      saleConfiguration: row.saleMode == 'measured'
          ? MeasuredSaleConfiguration(
              saleUnitId: row.saleUnitId!,
              priceReferenceQuantityAtomic: row.priceReferenceQuantityAtomic!,
            )
          : const UnitSaleConfiguration(),
      active: row.active,
      version: row.version,
      createdEventId: row.createdEventId,
      lastEventId: row.lastEventId,
      lastServerSequence: row.lastServerSequence,
    );
  }

  ProductoVarianteProjection _variantFromRow(
    drift.ProductVariantRow row,
    bool known,
    bool offerKnown,
  ) {
    return ProductoVarianteProjection(
      id: row.id,
      productoId: row.productId,
      nombre: row.name,
      nameKey: row.nameKey,
      codigoBarras: row.barcode,
      barcodeSource: row.barcodeSource,
      barcodeGeneratedAtMs: row.barcodeGeneratedAtMs,
      precioVentaMenor: row.salePriceMinor,
      costoEstandarMenor: row.standardCostMinor,
      inventoryItemId: row.inventoryItemId,
      replenishment: SupplierReplenishmentPatch.values(
        supplierId: row.currentSupplierId,
        targetAtomic: row.targetStockAtomic,
      ),
      minimumStockAtomic: row.minimumStockAtomic,
      offerPriceMinor: row.offerPriceMinor,
      knowsOfferPrice: offerKnown,
      knowsMinimumStock: known,
      orden: row.sortOrder,
      active: row.active,
      version: row.version,
      createdEventId: row.createdEventId,
      lastEventId: row.lastEventId,
      lastServerSequence: row.lastServerSequence,
    );
  }
}
