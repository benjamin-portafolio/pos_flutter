import '../payloads/supplier_replenishment_patch.dart';
import '../../../domain/articulos/sale_configuration.dart';
import 'sync_projection.dart';
import '../payloads/producto_creado_payload.dart';
import '../models/sync_event.dart';

abstract interface class ProductoProjectionStore {
  Future<String> consumptionConfigurationKey(String variantId);

  Future<ProductoCreadoPayload> snapshot(String productId);
  Future<void> applyUpdate(
    SyncEvent event,
    ProductoCreadoPayload state, {
    bool restore = false,
    bool deleteProduct = false,
    String? baseEventId,
  });

  Future<ProductoProjection?> findProductById(String id);

  Future<ProductoVarianteProjection?> findVariantById(String id);

  Future<ProductoVarianteProjection?> findVariantByInventoryItemId(
    String inventoryItemId,
  );

  Future<List<ProductoVarianteProjection>> findVariantsByProductId(
    String productId,
  );

  Future<List<ProductoProjection>> findProductsByCategoryId(String categoryId);

  Future<void> insertProduct(ProductoProjection projection);

  Future<void> insertVariant(ProductoVarianteProjection projection);

  Future<void> insertRecipeComponent(
    ProductoRecetaComponenteProjection projection,
  );

  Future<void> updateProduct(ProductoProjection projection);

  Future<void> advanceLastServerSequence(String productId, int serverSequence);

  Future<void> advanceProductLastServerSequence(
    String productId,
    int serverSequence,
  );

  Future<void> deleteProductById(String id);

  Future<void> deleteCreatedByEvent(String eventId);
}

class ProductoProjection extends SyncProjection {
  const ProductoProjection({
    required super.id,
    required this.nombre,
    required this.categoriaId,
    this.saleConfiguration = const UnitSaleConfiguration(),
    required super.active,
    required super.version,
    required super.createdEventId,
    required super.lastEventId,
    required super.lastServerSequence,
  });
  final String nombre;
  final String? categoriaId;
  final SaleConfiguration saleConfiguration;
}

class ProductoVarianteProjection extends SyncProjection {
  const ProductoVarianteProjection({
    required super.id,
    required this.productoId,
    this.nombre,
    this.nameKey,
    this.codigoBarras,
    this.barcodeSource,
    this.barcodeGeneratedAtMs,
    required this.precioVentaMenor,
    this.costoEstandarMenor,
    this.minimumStockAtomic,
    this.replenishment = const SupplierReplenishmentPatch.preserve(),
    this.offerPriceMinor,
    this.knowsOfferPrice = false,
    this.knowsMinimumStock = false,
    this.inventoryItemId,
    required this.orden,
    required super.active,
    required super.version,
    required super.createdEventId,
    required super.lastEventId,
    required super.lastServerSequence,
  });
  final String productoId;
  final String? nombre;
  final String? nameKey;

  /// Código de barras opcional, solo dígitos, conservado como texto.
  final String? codigoBarras;
  final String? barcodeSource;
  final int? barcodeGeneratedAtMs;
  final int precioVentaMenor;
  final int? costoEstandarMenor;

  /// Umbral atómico y conocimiento del contrato, independiente de SQL null.
  final SupplierReplenishmentPatch replenishment;
  final int? minimumStockAtomic;
  final int? offerPriceMinor;
  final bool knowsOfferPrice;
  final bool knowsMinimumStock;
  final String? inventoryItemId;
  final int orden;
}

class ProductoRecetaComponenteProjection {
  const ProductoRecetaComponenteProjection({
    required this.varianteId,
    required this.inventoryItemId,
    required this.quantityAtomic,
  });
  final String varianteId;
  final String inventoryItemId;
  final int quantityAtomic;
}
