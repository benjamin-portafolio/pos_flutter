import '../../../domain/articulos/barcode_source.dart';
import 'supplier_replenishment_patch.dart';
import 'producto_proveedor_precio.dart';
import 'producto_proveedor_dependencia.dart';
import '../../../domain/articulos/codigo_barras.dart';
import '../../../domain/articulos/costo_estandar.dart';
import '../../../domain/articulos/nombre_producto.dart';
import '../../../domain/articulos/nombre_variante.dart';
import '../../../domain/articulos/precio_venta.dart';
import '../../../domain/articulos/sale_configuration.dart';
import '../../../domain/articulos/sale_mode.dart';

class ProductoCreadoPayload {
  const ProductoCreadoPayload._({
    required this.nombre,
    required this.categoriaId,
    required this.saleConfiguration,
    required this.variantes,
    required this.dependenciaCategoria,
    required this.dependenciasInventario,
    required this.dependenciasProveedores,
  });

  static const aggregateType = 'product';
  static const eventType = 'producto_creado';
  final String nombre;
  final String? categoriaId;
  final SaleConfiguration saleConfiguration;
  final List<ProductoCreadoVariante> variantes;
  final ProductoCreadoDependencia? dependenciaCategoria;
  final List<ProductoCreadoInventarioDependencia> dependenciasInventario;
  final List<ProductoProveedorDependencia> dependenciasProveedores;

  /// Proveedores presentes en este estado; una ausencia legada no inventa IDs.
  Set<String> get supplierIds => _supplierIds(variantes);

  /// Consulta el conocimiento del campo en metadatos históricos de proyección.
  /// Un evento anterior sin snapshot de variantes no acredita conocimiento;
  /// si lo incluye, suppliers conserva las mismas validaciones del contrato.
  static bool knowsSuppliers(Map<String, Object?> json) {
    final variants = json['variants'];
    if (variants is! List || variants.isEmpty) return false;
    final lists = [
      for (final v in variants)
        ProductoProveedorPrecio.parseVariant(_requiredMap(v, 'variant')),
    ];
    final known = lists.first != null;
    if (lists.any((s) => (s != null) != known)) {
      throw const FormatException('Snapshot parcial de proveedores.');
    }
    return known;
  }

  /// Presencia uniforme del umbral; el valor null por sí solo no la acredita.
  bool get knowsOfferPrice => variantes.first.knowsOfferPrice;
  static bool knowsOfferPriceJson(Map<String, Object?> json) {
    final values = json['variants'];
    if (values is! List || values.isEmpty) return false;
    final flags = values
        .map((v) => (v as Map).containsKey('offer_price_minor'))
        .toList();
    if (flags.any((v) => v != flags.first)) {
      throw const FormatException('Snapshot parcial de oferta.');
    }
    return flags.first;
  }

  ProductoCreadoPayload withKnownOfferPrice() {
    final json = toJson();
    json['variants'] = variantes
        .map(
          (v) => <String, Object?>{
            ...v.toJson(),
            'offer_price_minor': v.offerPriceMinor,
          },
        )
        .toList();
    return ProductoCreadoPayload.fromJson(json);
  }

  ProductoCreadoPayload withKnownReplenishment() {
    final json = toJson();
    json['variants'] = [
      for (final v in variantes)
        <String, Object?>{
          'current_supplier_id': null,
          'target_stock_atomic': null,
          ...v.toJson(),
        },
    ];
    return ProductoCreadoPayload.fromJson(json);
  }

  bool get knowsMinimumStock => variantes.first.knowsMinimumStock;

  static bool knowsMinimumStockJson(Map<String, Object?> json) {
    final variants = json['variants'];
    if (variants is! List || variants.isEmpty) return false;
    final known = variants
        .map(
          (v) => ProductoCreadoVariante.fromJson(
            _requiredMap(v, 'variant'),
            fieldName: 'variant',
          ).knowsMinimumStock,
        )
        .toList();
    if (known.any((v) => v != known.first)) {
      throw const FormatException('Snapshot parcial de minimum_stock_atomic.');
    }
    return known.first;
  }

  /// Promoción explícita de una base legada: ausencia pasa a null conocido.
  /// No reescribe eventos históricos ni cambia otros campos o proveedores.
  ProductoCreadoPayload withKnownMinimumStock() => ProductoCreadoPayload.create(
    nombre: nombre,
    categoriaId: categoriaId,
    saleConfiguration: saleConfiguration,
    dependenciaCategoria: dependenciaCategoria,
    dependenciasInventario: dependenciasInventario,
    dependenciasProveedores: dependenciasProveedores,
    variantes: [
      for (final v in variantes)
        ProductoCreadoVariante.create(
          id: v.id,
          nombre: v.nombre,
          codigoBarras: v.codigoBarras,
          barcodeSource: v.barcodeSource,
          barcodeGeneratedAtMs: v.barcodeGeneratedAtMs,
          precioVentaMenor: v.precioVentaMenor,
          costoEstandarMenor: v.costoEstandarMenor,
          inventoryItemId: v.inventoryItemId,
          componentesReceta: v.componentesReceta,
          proveedores: v.proveedores,
          replenishment: v.replenishment,
          minimumStockAtomic: v.minimumStockAtomic,
          offerPriceMinor: v.offerPriceMinor,
          knowsOfferPrice: v.knowsOfferPrice,
          knowsMinimumStock: true,
          orden: v.orden,
        ),
    ],
  );

  /// Completa una lectura actual sin alterar el formato de eventos históricos.
  /// Solo una base legada sin relaciones puede promoverse a conjuntos vacíos.
  ProductoCreadoPayload withKnownSuppliers() => ProductoCreadoPayload.create(
    nombre: nombre,
    categoriaId: categoriaId,
    saleConfiguration: saleConfiguration,
    dependenciaCategoria: dependenciaCategoria,
    dependenciasInventario: dependenciasInventario,
    dependenciasProveedores: dependenciasProveedores,
    variantes: [
      for (final v in variantes)
        ProductoCreadoVariante.create(
          id: v.id,
          nombre: v.nombre,
          codigoBarras: v.codigoBarras,
          barcodeSource: v.barcodeSource,
          barcodeGeneratedAtMs: v.barcodeGeneratedAtMs,
          precioVentaMenor: v.precioVentaMenor,
          costoEstandarMenor: v.costoEstandarMenor,
          inventoryItemId: v.inventoryItemId,
          componentesReceta: v.componentesReceta,
          proveedores: v.proveedores ?? const [],
          replenishment: v.replenishment,
          minimumStockAtomic: v.minimumStockAtomic,
          offerPriceMinor: v.offerPriceMinor,
          knowsOfferPrice: v.knowsOfferPrice,
          knowsMinimumStock: v.knowsMinimumStock,
          orden: v.orden,
        ),
    ],
  );

  factory ProductoCreadoPayload.create({
    required String nombre,
    required String? categoriaId,
    required SaleConfiguration saleConfiguration,
    required List<ProductoCreadoVariante> variantes,
    ProductoCreadoDependencia? dependenciaCategoria,
    List<ProductoCreadoInventarioDependencia> dependenciasInventario = const [],
    List<ProductoProveedorDependencia> dependenciasProveedores = const [],
  }) {
    final normalizedName = NombreProducto.fromInput(nombre).value;
    final normalizedCategoryId = _optionalNonEmptyString(
      categoriaId,
      'product.category_id',
    );
    _validateCategoryDependency(normalizedCategoryId, dependenciaCategoria);
    final validatedVariants = _validateVariants(variantes);
    final validatedInventoryDependencies = _validateInventoryDependencies(
      validatedVariants,
      dependenciasInventario,
    );
    return ProductoCreadoPayload._(
      nombre: normalizedName,
      categoriaId: normalizedCategoryId,
      saleConfiguration: saleConfiguration,
      variantes: validatedVariants,
      dependenciaCategoria: dependenciaCategoria,
      dependenciasInventario: validatedInventoryDependencies,
      dependenciasProveedores: ProductoProveedorDependencia.validate(
        _supplierIds(validatedVariants),
        dependenciasProveedores,
      ),
    );
  }

  factory ProductoCreadoPayload.simple({
    required String nombre,
    required String? categoriaId,
    required String varianteId,
    required int precioVentaMenor,
    SaleConfiguration saleConfiguration = const UnitSaleConfiguration(),
    ProductoCreadoDependencia? dependenciaCategoria,
  }) {
    return ProductoCreadoPayload.create(
      nombre: nombre,
      categoriaId: categoriaId,
      saleConfiguration: saleConfiguration,
      variantes: [
        ProductoCreadoVariante.create(
          id: varianteId,
          nombre: null,
          precioVentaMenor: precioVentaMenor,
          costoEstandarMenor: null,
          orden: 0,
        ),
      ],
      dependenciaCategoria: dependenciaCategoria,
      dependenciasInventario: const [],
    );
  }

  factory ProductoCreadoPayload.fromJson(Map<String, Object?> json) {
    final product = _requiredMap(json['product'], 'product');
    final nombre = NombreProducto.fromInput(
      _requiredString(product['name'], 'product.name'),
    ).value;
    final categoriaId = _optionalNonEmptyString(
      product['category_id'],
      'product.category_id',
    );
    final saleConfiguration = product.containsKey('sale_configuration')
        ? _parseSaleConfiguration(product['sale_configuration'])
        : const UnitSaleConfiguration();

    final variantsJson = json['variants'];
    if (variantsJson is! List || variantsJson.isEmpty) {
      throw const FormatException(
        'producto_creado requiere una o más variantes.',
      );
    }
    final variantes = <ProductoCreadoVariante>[];
    for (var index = 0; index < variantsJson.length; index++) {
      variantes.add(
        ProductoCreadoVariante.fromJson(
          _requiredMap(variantsJson[index], 'variants[$index]'),
          fieldName: 'variants[$index]',
        ),
      );
    }

    final dependencies = json['dependencies'];
    if (dependencies is! List) {
      throw const FormatException(
        'producto_creado requiere dependencies como arreglo.',
      );
    }
    ProductoCreadoDependencia? categoryDependency;
    var categoryDependencySeen = false;
    String? saleUnitDependencyId;
    final inventoryDependencies = <ProductoCreadoInventarioDependencia>[];
    final supplierDependencies = <ProductoProveedorDependencia>[];
    for (var index = 0; index < dependencies.length; index++) {
      final dependency = _requiredMap(
        dependencies[index],
        'dependencies[$index]',
      );
      switch (dependency['ref_type']) {
        case 'category':
          if (categoryDependencySeen) {
            throw const FormatException(
              'producto_creado no admite dependencias category duplicadas.',
            );
          }
          categoryDependencySeen = true;
          categoryDependency = _parseProductoCreadoDependencia(
            dependency,
            categoriaId: categoriaId,
            fieldName: 'dependencies[$index]',
          );
        case 'unit':
          if (saleUnitDependencyId != null) {
            throw const FormatException(
              'producto_creado no admite dependencias unit duplicadas.',
            );
          }
          if (dependency.keys.any(
            (key) => key != 'ref_type' && key != 'ref_id',
          )) {
            throw const FormatException(
              'La dependencia unit solo admite ref_type y ref_id.',
            );
          }
          saleUnitDependencyId = _requiredString(
            dependency['ref_id'],
            'dependencies[$index].ref_id',
          );
        case 'inventory_item':
          inventoryDependencies.add(
            ProductoCreadoInventarioDependencia.fromJson(
              dependency,
              fieldName: 'dependencies[$index]',
            ),
          );
        case 'supplier':
          supplierDependencies.add(
            ProductoProveedorDependencia.fromJson(dependency),
          );
        default:
          throw const FormatException(
            'producto_creado solo admite dependencias category, unit, inventory_item y supplier.',
          );
      }
    }

    if (categoriaId == null && categoryDependencySeen) {
      throw const FormatException(
        'La dependencia de categoria no coincide con product.category_id.',
      );
    }
    switch (saleConfiguration) {
      case UnitSaleConfiguration():
        if (saleUnitDependencyId != null) {
          throw const FormatException(
            'La venta por unidad no puede declarar dependencia unit.',
          );
        }
      case MeasuredSaleConfiguration():
        if (saleUnitDependencyId != saleConfiguration.saleUnitId) {
          throw const FormatException(
            'La dependencia unit no coincide con sale_unit_id.',
          );
        }
    }

    final validatedVariants = _validateVariants(variantes);
    return ProductoCreadoPayload._(
      nombre: nombre,
      categoriaId: categoriaId,
      saleConfiguration: saleConfiguration,
      variantes: validatedVariants,
      dependenciaCategoria: categoryDependency,
      dependenciasInventario: _validateInventoryDependencies(
        validatedVariants,
        inventoryDependencies,
      ),
      dependenciasProveedores: ProductoProveedorDependencia.validate(
        _supplierIds(validatedVariants),
        supplierDependencies,
      ),
    );
  }

  Map<String, Object?> toJson() => {
    'product': {
      'name': nombre,
      'category_id': categoriaId,
      'sale_configuration': _saleConfigurationToJson(saleConfiguration),
    },
    'variants': variantes.map((variant) => variant.toJson()).toList(),
    'dependencies': [
      if (dependenciaCategoria != null) dependenciaCategoria!.toJson(),
      if (saleConfiguration case final MeasuredSaleConfiguration measured)
        {'ref_type': 'unit', 'ref_id': measured.saleUnitId},
      ...dependenciasInventario.map((dependency) => dependency.toJson()),
      ...dependenciasProveedores.map((dependency) => dependency.toJson()),
    ],
  };
}

class ProductoCreadoVariante {
  const ProductoCreadoVariante._({
    required this.id,
    required this.nombre,
    required this.nameKey,
    required this.codigoBarras,
    required this.barcodeSource,
    required this.barcodeGeneratedAtMs,
    required this.precioVentaMenor,
    required this.costoEstandarMenor,
    required this.inventoryItemId,
    required this.minimumStockAtomic,
    required this.replenishment,
    required this.offerPriceMinor,
    required this.knowsOfferPrice,
    required this.knowsMinimumStock,
    required this.componentesReceta,
    required this.proveedores,
    required this.orden,
  });

  factory ProductoCreadoVariante.create({
    required String id,
    required String? nombre,
    required int precioVentaMenor,
    required int? costoEstandarMenor,
    String? codigoBarras,
    String? barcodeSource,
    int? barcodeGeneratedAtMs,
    String? inventoryItemId,
    int? minimumStockAtomic,
    SupplierReplenishmentPatch replenishment =
        const SupplierReplenishmentPatch.preserve(),
    int? offerPriceMinor,
    bool knowsOfferPrice = false,
    bool knowsMinimumStock = false,
    List<ProductoCreadoComponenteReceta> componentesReceta = const [],
    List<ProductoProveedorPrecio>? proveedores,
    required int orden,
  }) {
    if (minimumStockAtomic != null &&
        (minimumStockAtomic < 0 || minimumStockAtomic > 9007199254740991)) {
      throw const FormatException(
        'minimum_stock_atomic debe ser un entero seguro no negativo.',
      );
    }
    if (offerPriceMinor != null &&
        (offerPriceMinor <= 0 ||
            offerPriceMinor > 9007199254740991 ||
            offerPriceMinor > precioVentaMenor)) {
      throw const FormatException('Oferta inválida o mayor al normal.');
    }
    if (barcodeGeneratedAtMs != null &&
        (barcodeGeneratedAtMs < 1 ||
            barcodeGeneratedAtMs > 9007199254740991 ||
            codigoBarras == null ||
            barcodeSource != 'generated')) {
      throw const FormatException('Fecha de emisión incompatible.');
    }
    final normalizedName = NombreVariante.fromInput(nombre);
    final validatedComponents = _validateRecipeComponents(componentesReceta);
    final normalizedInventoryItemId = _optionalUuidV4(
      inventoryItemId,
      'inventory_item_id',
    );
    if (normalizedInventoryItemId != null && validatedComponents.isNotEmpty) {
      throw const FormatException(
        'Una variante no puede usar vínculo directo y receta simultáneamente.',
      );
    }
    return ProductoCreadoVariante._(
      id: _requiredUuidV4(id, 'variant_id'),
      nombre: normalizedName.value,
      nameKey: normalizedName.nameKey,
      codigoBarras: CodigoBarras.fromInput(codigoBarras).value,
      barcodeGeneratedAtMs: barcodeGeneratedAtMs,
      barcodeSource: normalizeBarcodeSource(
        CodigoBarras.fromInput(codigoBarras).value,
        barcodeSource,
      ),
      precioVentaMenor: PrecioVenta.fromUnidadMenor(
        precioVentaMenor,
      ).unidadMenor,
      costoEstandarMenor: costoEstandarMenor == null
          ? null
          : CostoEstandar.fromUnidadMenor(costoEstandarMenor).unidadMenor,
      inventoryItemId: normalizedInventoryItemId,
      replenishment: SupplierReplenishmentPatch.fromJson(
        replenishment.toJson(),
      ),
      minimumStockAtomic: minimumStockAtomic,
      offerPriceMinor: offerPriceMinor,
      knowsOfferPrice: knowsOfferPrice || offerPriceMinor != null,
      knowsMinimumStock: knowsMinimumStock || minimumStockAtomic != null,
      componentesReceta: validatedComponents,
      proveedores: ProductoProveedorPrecio.validate(proveedores),
      orden: orden,
    );
  }

  final String id;
  final String? nombre;
  final String? nameKey;

  /// Código de barras opcional, solo dígitos. Se mantiene como texto para
  /// conservar los ceros a la izquierda.
  final String? codigoBarras;
  final String? barcodeSource;
  final int? barcodeGeneratedAtMs;
  final int precioVentaMenor;
  final int? costoEstandarMenor;
  final String? inventoryItemId;

  /// Átomos no negativos, null desactiva el aviso. En constructores anteriores
  /// el null por defecto conserva desconocimiento: no expresa una retirada.
  final SupplierReplenishmentPatch replenishment;
  final int? minimumStockAtomic;
  final int? offerPriceMinor;
  final bool knowsOfferPrice;

  /// Distingue ausencia legada de null explícito. Un valor numérico siempre
  /// acredita conocimiento; para null explícito el constructor exige true.
  final bool knowsMinimumStock;
  final List<ProductoCreadoComponenteReceta> componentesReceta;

  /// null: campo legado ausente/desconocido; []: sin relaciones explícitas.
  final List<ProductoProveedorPrecio>? proveedores;
  final int orden;

  ProductoCreadoVariante conOrden(int nuevoOrden) => nuevoOrden == orden
      ? this
      : ProductoCreadoVariante._(
          id: id,
          nombre: nombre,
          nameKey: nameKey,
          codigoBarras: codigoBarras,
          barcodeSource: barcodeSource,
          barcodeGeneratedAtMs: barcodeGeneratedAtMs,
          precioVentaMenor: precioVentaMenor,
          costoEstandarMenor: costoEstandarMenor,
          inventoryItemId: inventoryItemId,
          replenishment: SupplierReplenishmentPatch.fromJson(
            replenishment.toJson(),
          ),
          minimumStockAtomic: minimumStockAtomic,
          offerPriceMinor: offerPriceMinor,
          knowsOfferPrice: knowsOfferPrice,
          knowsMinimumStock: knowsMinimumStock,
          componentesReceta: componentesReceta,
          proveedores: proveedores,
          orden: nuevoOrden,
        );

  factory ProductoCreadoVariante.fromJson(
    Map<String, Object?> json, {
    required String fieldName,
  }) {
    if (json['sku'] != null) {
      throw FormatException('$fieldName no admite SKU.');
    }
    final rawBarcode = json['barcode'];
    if (rawBarcode != null && rawBarcode is! String) {
      throw FormatException('$fieldName.barcode debe ser string o null.');
    }
    final rawName = json['name'];
    if (rawName != null && rawName is! String) {
      throw FormatException('$fieldName.name debe ser string o null.');
    }
    final standardCost = json.containsKey('standard_cost_minor')
        ? json['standard_cost_minor']
        : null;
    final parsedCost = standardCost == null
        ? null
        : _requiredInt(standardCost, '$fieldName.standard_cost_minor');
    // Compatibilidad: is_default de eventos anteriores se ignora.
    // El contrato actual solo conserva el orden de las variantes.
    final recipeComponents = _parseRecipeComponents(
      json['inventory_configuration'],
      fieldName: '$fieldName.inventory_configuration',
    );
    try {
      return ProductoCreadoVariante.create(
        id: _requiredString(json['variant_id'], '$fieldName.variant_id'),
        nombre: rawName as String?,
        precioVentaMenor: _requiredInt(
          json['sale_price_minor'],
          '$fieldName.sale_price_minor',
        ),
        costoEstandarMenor: parsedCost,
        minimumStockAtomic: _optionalMinimumStockAtomic(
          json['minimum_stock_atomic'],
          '$fieldName.minimum_stock_atomic',
        ),
        replenishment: SupplierReplenishmentPatch.fromJson(json),
        knowsMinimumStock: json.containsKey('minimum_stock_atomic'),
        offerPriceMinor: json['offer_price_minor'] == null
            ? null
            : _requiredInt(
                json['offer_price_minor'],
                '$fieldName.offer_price_minor',
              ),
        knowsOfferPrice: json.containsKey('offer_price_minor'),
        codigoBarras: rawBarcode as String?,
        barcodeGeneratedAtMs: json['barcode_generated_at_ms'] == null
            ? null
            : _requiredInt(
                json['barcode_generated_at_ms'],
                '$fieldName.barcode_generated_at_ms',
              ),
        barcodeSource: normalizeBarcodeSource(
          CodigoBarras.fromInput(rawBarcode).value,
          json['barcode_source'],
        ),
        inventoryItemId: _optionalNonEmptyString(
          json['inventory_item_id'],
          '$fieldName.inventory_item_id',
        ),
        componentesReceta: recipeComponents,
        proveedores: ProductoProveedorPrecio.parseVariant(json),
        orden: _requiredInt(json['sort_order'], '$fieldName.sort_order'),
      );
    } on ArgumentError catch (error) {
      throw FormatException(
        error.message?.toString() ?? '$fieldName inválida.',
      );
    }
  }

  Map<String, Object?> toJson() => {
    ...replenishment.toJson(),
    'variant_id': id,
    'name': nombre,
    'sku': null,
    'barcode': codigoBarras,
    if (codigoBarras != null) 'barcode_source': barcodeSource,
    if (barcodeGeneratedAtMs != null)
      'barcode_generated_at_ms': barcodeGeneratedAtMs,
    'sale_price_minor': precioVentaMenor,
    'standard_cost_minor': costoEstandarMenor,
    if (knowsMinimumStock) 'minimum_stock_atomic': minimumStockAtomic,
    if (knowsOfferPrice) 'offer_price_minor': offerPriceMinor,
    if (inventoryItemId != null) 'inventory_item_id': inventoryItemId,
    if (componentesReceta.isNotEmpty)
      'inventory_configuration': {
        'enabled': true,
        'components': componentesReceta
            .map((component) => component.toJson())
            .toList(growable: false),
      },
    if (proveedores != null)
      'suppliers': proveedores!.map((supplier) => supplier.toJson()).toList(),
    'sort_order': orden,
  };
}

class ProductoCreadoComponenteReceta {
  const ProductoCreadoComponenteReceta._({
    required this.inventoryItemId,
    required this.quantityAtomic,
  });

  factory ProductoCreadoComponenteReceta.create({
    required String inventoryItemId,
    required int quantityAtomic,
  }) {
    if (quantityAtomic <= 0 || quantityAtomic > 9007199254740991) {
      throw const FormatException(
        'quantity_atomic debe ser positivo y estar dentro del rango seguro.',
      );
    }
    return ProductoCreadoComponenteReceta._(
      inventoryItemId: _requiredUuidV4(
        inventoryItemId,
        'recipe_component.inventory_item_id',
      ),
      quantityAtomic: quantityAtomic,
    );
  }

  factory ProductoCreadoComponenteReceta.fromJson(
    Map<String, Object?> json, {
    required String fieldName,
  }) {
    if (json.keys.any(
      (key) => key != 'inventory_item_id' && key != 'quantity_atomic',
    )) {
      throw FormatException(
        '$fieldName solo admite inventory_item_id y quantity_atomic.',
      );
    }
    return ProductoCreadoComponenteReceta.create(
      inventoryItemId: _requiredString(
        json['inventory_item_id'],
        '$fieldName.inventory_item_id',
      ),
      quantityAtomic: _requiredInt(
        json['quantity_atomic'],
        '$fieldName.quantity_atomic',
      ),
    );
  }

  final String inventoryItemId;
  final int quantityAtomic;

  Map<String, Object?> toJson() => {
    'inventory_item_id': inventoryItemId,
    'quantity_atomic': quantityAtomic,
  };
}

class ProductoCreadoDependencia {
  const ProductoCreadoDependencia({
    required this.refId,
    required this.dependsOnEventId,
  });
  final String refId;
  final String dependsOnEventId;

  Map<String, Object?> toJson() => {
    'ref_type': 'category',
    'ref_id': refId,
    'depends_on_event_id': dependsOnEventId,
  };
}

class ProductoCreadoInventarioDependencia {
  const ProductoCreadoInventarioDependencia({
    required this.refId,
    this.dependsOnEventId,
  });
  final String refId;
  final String? dependsOnEventId;

  factory ProductoCreadoInventarioDependencia.fromJson(
    Map<String, Object?> json, {
    required String fieldName,
  }) {
    if (json.keys.any(
      (key) =>
          key != 'ref_type' && key != 'ref_id' && key != 'depends_on_event_id',
    )) {
      throw FormatException(
        '$fieldName solo admite ref_type, ref_id y depends_on_event_id.',
      );
    }
    return ProductoCreadoInventarioDependencia(
      refId: _requiredUuidV4(
        _requiredString(json['ref_id'], '$fieldName.ref_id'),
        '$fieldName.ref_id',
      ),
      dependsOnEventId: _optionalUuidV4(
        _optionalNonEmptyString(
          json['depends_on_event_id'],
          '$fieldName.depends_on_event_id',
        ),
        '$fieldName.depends_on_event_id',
      ),
    );
  }

  Map<String, Object?> toJson() => {
    'ref_type': 'inventory_item',
    'ref_id': refId,
    if (dependsOnEventId != null) 'depends_on_event_id': dependsOnEventId,
  };
}

List<ProductoCreadoComponenteReceta> _parseRecipeComponents(
  Object? value, {
  required String fieldName,
}) {
  if (value == null) return const [];
  final configuration = _requiredMap(value, fieldName);
  final enabled = configuration['enabled'];
  if (enabled is! bool) {
    throw FormatException('$fieldName.enabled debe ser booleano.');
  }
  final rawComponents = configuration['components'];
  if (!enabled) {
    if (rawComponents != null) {
      throw FormatException(
        '$fieldName deshabilitada no puede declarar componentes.',
      );
    }
    return const [];
  }
  if (rawComponents is! List || rawComponents.isEmpty) {
    throw FormatException(
      '$fieldName habilitada como receta requiere componentes.',
    );
  }
  return _validateRecipeComponents([
    for (var index = 0; index < rawComponents.length; index++)
      ProductoCreadoComponenteReceta.fromJson(
        _requiredMap(rawComponents[index], '$fieldName.components[$index]'),
        fieldName: '$fieldName.components[$index]',
      ),
  ]);
}

List<ProductoCreadoComponenteReceta> _validateRecipeComponents(
  List<ProductoCreadoComponenteReceta> components,
) {
  final ids = <String>{};
  for (final component in components) {
    if (!ids.add(component.inventoryItemId)) {
      throw const FormatException(
        'Un recurso de inventario no puede repetirse en la misma receta.',
      );
    }
  }
  final sorted = List<ProductoCreadoComponenteReceta>.of(components)
    ..sort(
      (left, right) => left.inventoryItemId.compareTo(right.inventoryItemId),
    );
  return List.unmodifiable(sorted);
}

List<ProductoCreadoVariante> _validateVariants(
  List<ProductoCreadoVariante> variants,
) {
  if (variants.isEmpty) {
    throw const FormatException(
      'producto_creado requiere una o más variantes.',
    );
  }
  if (variants.any(
    (v) => v.knowsOfferPrice != variants.first.knowsOfferPrice,
  )) {
    throw const FormatException('Snapshot parcial de oferta.');
  }
  if (variants.any((v) => v.proveedores == null) &&
      variants.any((v) => v.proveedores != null)) {
    throw const FormatException(
      'Todas las variantes deben declarar suppliers o conservar su ausencia legada.',
    );
  }
  if (variants.any(
    (v) => v.knowsMinimumStock != variants.first.knowsMinimumStock,
  )) {
    throw const FormatException('Snapshot parcial de minimum_stock_atomic.');
  }
  final ids = <String>{};
  final nameKeys = <String>{};
  final inventoryItemIds = <String>{};
  for (var index = 0; index < variants.length; index++) {
    final variant = variants[index];
    if (!ids.add(variant.id)) {
      throw const FormatException('Los IDs de variantes no pueden repetirse.');
    }
    final nameKey = variant.nameKey;
    if (nameKey != null && !nameKeys.add(nameKey)) {
      throw const FormatException(
        'Los nombres de variantes no pueden repetirse.',
      );
    }
    final inventoryItemId = variant.inventoryItemId;
    if (inventoryItemId != null && !inventoryItemIds.add(inventoryItemId)) {
      throw const FormatException(
        'Un recurso de inventario solo puede vincularse directamente con una variante.',
      );
    }
    if (variant.orden != index) {
      throw const FormatException(
        'sort_order debe ser consecutivo desde cero.',
      );
    }
  }
  return List.unmodifiable(variants);
}

List<ProductoCreadoInventarioDependencia> _validateInventoryDependencies(
  List<ProductoCreadoVariante> variants,
  List<ProductoCreadoInventarioDependencia> dependencies,
) {
  final expectedIds = variants
      .expand(
        (variant) => [
          if (variant.inventoryItemId != null) variant.inventoryItemId!,
          ...variant.componentesReceta.map(
            (component) => component.inventoryItemId,
          ),
        ],
      )
      .toSet();
  final actualIds = <String>{};
  for (final dependency in dependencies) {
    if (!actualIds.add(dependency.refId)) {
      throw const FormatException(
        'producto_creado no admite dependencias inventory_item duplicadas.',
      );
    }
  }
  if (expectedIds.length != actualIds.length ||
      !expectedIds.containsAll(actualIds)) {
    throw const FormatException(
      'Las dependencias inventory_item deben coincidir con los vínculos directos y componentes de receta.',
    );
  }
  return List.unmodifiable(dependencies);
}

void _validateCategoryDependency(
  String? categoryId,
  ProductoCreadoDependencia? dependency,
) {
  if (categoryId == null && dependency != null) {
    throw const FormatException(
      'Un producto sin categoria no puede declarar dependencia de categoria.',
    );
  }
  if (dependency != null && dependency.refId != categoryId) {
    throw const FormatException(
      'La dependencia no coincide con product.category_id.',
    );
  }
}

SaleConfiguration _parseSaleConfiguration(Object? value) {
  final json = _requiredMap(value, 'product.sale_configuration');
  final modeValue = _requiredString(
    json['mode'],
    'product.sale_configuration.mode',
  );
  switch (modeValue) {
    case 'unit':
      if (json.containsKey('sale_unit_id') ||
          json.containsKey('price_reference_quantity_atomic')) {
        throw const FormatException(
          'La venta por unidad no admite campos medidos.',
        );
      }
      return const UnitSaleConfiguration();
    case 'measured':
      final reference = _requiredInt(
        json['price_reference_quantity_atomic'],
        'product.sale_configuration.price_reference_quantity_atomic',
      );
      if (reference <= 0) {
        throw const FormatException(
          'price_reference_quantity_atomic debe ser positivo.',
        );
      }
      return MeasuredSaleConfiguration(
        saleUnitId: _requiredString(
          json['sale_unit_id'],
          'product.sale_configuration.sale_unit_id',
        ),
        priceReferenceQuantityAtomic: reference,
      );
    default:
      throw FormatException('Modo de venta no soportado: $modeValue.');
  }
}

Map<String, Object?> _saleConfigurationToJson(
  SaleConfiguration configuration,
) => switch (configuration) {
  UnitSaleConfiguration() => {'mode': SaleMode.unit.code},
  MeasuredSaleConfiguration() => {
    'mode': SaleMode.measured.code,
    'sale_unit_id': configuration.saleUnitId,
    'price_reference_quantity_atomic':
        configuration.priceReferenceQuantityAtomic,
  },
};

ProductoCreadoDependencia? _parseProductoCreadoDependencia(
  Map<String, Object?> json, {
  required String? categoriaId,
  required String fieldName,
}) {
  final refId = _requiredString(json['ref_id'], '$fieldName.ref_id');
  if (refId != categoriaId) {
    throw const FormatException(
      'La dependencia de categoria no coincide con product.category_id.',
    );
  }

  if (json.containsKey('depends_on_event_id')) {
    return ProductoCreadoDependencia(
      refId: refId,
      dependsOnEventId: _requiredString(
        json['depends_on_event_id'],
        '$fieldName.depends_on_event_id',
      ),
    );
  }

  final baseEventId = _optionalNonEmptyString(
    json['base_event_id'],
    '$fieldName.base_event_id',
  );
  final baseVersion = _requiredInt(
    json['base_version'],
    '$fieldName.base_version',
  );
  final baseServerSequence = _optionalNonNegativeInt(
    json['base_server_sequence'],
    '$fieldName.base_server_sequence',
  );
  if (baseVersion < 1) {
    throw FormatException('$fieldName.base_version debe ser >= 1.');
  }
  if (baseEventId == null && baseServerSequence == null) {
    throw FormatException(
      '$fieldName requiere base_event_id o base_server_sequence.',
    );
  }
  if (baseEventId == null) return null;

  return ProductoCreadoDependencia(refId: refId, dependsOnEventId: baseEventId);
}

Map<String, Object?> _requiredMap(Object? value, String fieldName) {
  if (value is Map<String, Object?>) return value;
  if (value is Map) {
    return value.map((key, value) => MapEntry(key.toString(), value));
  }
  throw FormatException('producto_creado requiere $fieldName como objeto.');
}

String _requiredString(Object? value, String fieldName) {
  if (value is! String || value.trim().isEmpty) {
    throw FormatException('producto_creado requiere $fieldName.');
  }
  return value.trim();
}

String _requiredUuidV4(String value, String fieldName) {
  final normalized = _requiredString(value, fieldName);
  if (!RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$',
    caseSensitive: false,
  ).hasMatch(normalized)) {
    throw FormatException('$fieldName debe ser un UUID v4.');
  }
  return normalized;
}

String? _optionalUuidV4(String? value, String fieldName) {
  if (value == null) return null;
  return _requiredUuidV4(value, fieldName);
}

String? _optionalNonEmptyString(Object? value, String fieldName) {
  if (value == null) return null;
  if (value is! String) {
    throw FormatException('$fieldName debe ser string o null.');
  }
  final normalized = value.trim();
  return normalized.isEmpty ? null : normalized;
}

int _requiredInt(Object? value, String fieldName) {
  final parsed = switch (value) {
    int() => value,
    num() when value == value.roundToDouble() => value.toInt(),
    _ => null,
  };
  if (parsed == null) {
    throw FormatException('$fieldName debe ser un entero.');
  }
  return parsed;
}

int? _optionalNonNegativeInt(Object? value, String fieldName) {
  if (value == null) return null;
  final parsed = _requiredInt(value, fieldName);
  if (parsed < 0) {
    throw FormatException('$fieldName debe ser >= 0 o null.');
  }
  return parsed;
}

Set<String> _supplierIds(List<ProductoCreadoVariante> variants) => {
  for (final variant in variants)
    for (final supplier
        in variant.proveedores ?? const <ProductoProveedorPrecio>[])
      supplier.supplierId,
};

// El rango se valida también en create. Este guard evita convertir NaN o
// infinito antes de que el contrato pueda rechazarlos como formato inválido.
int? _optionalMinimumStockAtomic(Object? value, String fieldName) {
  if (value == null) return null;
  if (value is! num || !value.isFinite) {
    throw FormatException('$fieldName debe ser un entero seguro o null.');
  }
  return _requiredInt(value, fieldName);
}
