import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import '../../../../application/config/app_config_controller.dart';
import '../../../../application/edicion_masiva/cambio_explicito.dart';
import '../../../../domain/repositories/proveedor_repository.dart';
import '../../../../domain/articulos/nombre_producto.dart';
import '../../../../domain/articulos/nombre_variante.dart';
import '../../../../domain/articulos/codigo_barras.dart';
import '../../../../domain/articulos/costo_estandar.dart';
import '../../../../domain/articulos/precio_venta.dart';
import '../../../../domain/articulos/sale_configuration.dart';
import '../../../../domain/articulos/sale_mode.dart';
import '../../../../domain/categorias/categoria.dart';
import '../../../../domain/inventario/dimension_unidad.dart';
import '../../../../domain/inventario/unidad_inventario.dart';
import '../../../../domain/repositories/recurso_inventario_repository.dart';
import '../recursos/models/inventory_movement_draft.dart';
import '../recursos/models/inventory_resource_form_result.dart';
import 'models/articulo_form_result.dart';
import 'widgets/advanced_variants_section.dart';
import 'widgets/currency_input_formatter.dart';
import 'widgets/variant_editor_screen.dart';

class ArticleFormScreen extends StatefulWidget {
  const ArticleFormScreen({
    required this.categorias,
    required this.unidadesVenta,
    this.onSave,
    this.initialValue,
    this.initialVariantId,
    this.initialBarcode,
    this.inventoryResourceRepository,
    this.onCreateInventoryResource,
    this.onRegisterInventoryMovement,
    this.proveedorRepository,
    this.appConfigController,
    super.key,
  });

  final List<Categoria> categorias;
  final List<UnidadInventario> unidadesVenta;
  final Future<void> Function(ArticuloFormResult result)? onSave;
  final ArticuloFormResult? initialValue;

  /// Variante encontrada por el lector; se ubica y destaca sin cambiar datos.
  final String? initialVariantId;

  /// Código leído al iniciar un alta; no convierte el formulario en edición.
  final String? initialBarcode;
  final ProveedorRepository? proveedorRepository;
  final AppConfigController? appConfigController;
  bool get editing => initialValue != null;
  bool get preview => editing && onSave == null;
  final RecursoInventarioRepository? inventoryResourceRepository;
  final Future<void> Function(InventoryResourceFormResult result)?
  onCreateInventoryResource;

  /// Registra un movimiento sobre el recurso ya vinculado de una variante. Se
  /// guarda por separado del artículo y no transporta nombre ni unidad.
  final Future<void> Function(String inventoryItemId, InventoryMovementDraft)?
  onRegisterInventoryMovement;

  @override
  State<ArticleFormScreen> createState() => _ArticleFormScreenState();
}

class _ArticleFormScreenState extends State<ArticleFormScreen> {
  static const _noCategoryValue = '';

  final _formKey = GlobalKey<FormState>();
  final _initialVariantKey = GlobalKey();
  final _nameController = TextEditingController();
  final _priceController = TextEditingController();
  String? _selectedCategoryId;
  SaleMode _saleMode = SaleMode.unit;
  UnidadInventario? _selectedSaleUnit;
  _ArticleCreationMode _creationMode = _ArticleCreationMode.simple;
  bool _showSaleUnitError = false;
  String? _saveError;
  bool _saving = false;
  bool _canPop = false;
  bool _deleteProduct = false;
  List<ArticuloFormVarianteResult>? _advancedVariants;
  String? _variantListError;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialValue;
    if (initial == null) {
      final code = CodigoBarras.fromInput(widget.initialBarcode).value;
      if (code != null) {
        _creationMode = _ArticleCreationMode.advanced;
        _advancedVariants = [
          ArticuloFormVarianteResult(
            nombre: null,
            precioVenta: '',
            costoEstandar: null,
            codigoBarras: code,
            barcodeSource: 'scanned',
          ),
        ];
      }
      return;
    }
    _nameController.text = initial.nombre;
    _selectedCategoryId = initial.categoriaId;
    _saleMode = initial.saleConfiguration.mode;
    _selectedSaleUnit = widget.unidadesVenta
        .where((unit) => unit.id == initial.saleConfiguration.saleUnitId)
        .firstOrNull;
    _advancedVariants = List.of(initial.variantes);
    _priceController.text = initial.variantes.first.precioVenta;
    _creationMode = _ArticleCreationMode.advanced;
    if (widget.initialVariantId != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        final target = _initialVariantKey.currentContext;
        if (mounted && target != null) {
          Scrollable.ensureVisible(target, alignment: 0.1);
        }
      });
    }
  }

  @override
  void dispose() {
    _nameController.dispose();
    _priceController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;

    return PopScope<bool>(
      canPop: _canPop,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) _requestClose();
      },
      child: Scaffold(
        appBar: AppBar(
          leadingWidth: widget.editing && !widget.preview ? 104 : null,
          leading: Row(
            children: [
              IconButton(
                onPressed: _saving ? null : _requestClose,
                icon: const Icon(Icons.close),
                tooltip: 'Cancelar',
              ),
              if (widget.editing && !widget.preview)
                IconButton.filled(
                  key: const Key('delete_article_button'),
                  onPressed: _saving ? null : _requestDelete,
                  style: IconButton.styleFrom(
                    backgroundColor: colorScheme.error,
                    foregroundColor: colorScheme.onError,
                  ),
                  icon: const Icon(Icons.delete_outline),
                  tooltip: 'Eliminar artículo',
                ),
            ],
          ),
          title: Text(
            widget.preview
                ? 'VER ARTÍCULO'
                : widget.editing
                ? 'EDITAR ARTÍCULO'
                : 'AÑADIR ARTÍCULO',
          ),
          actions: [
            if (!widget.preview && _hasChanges)
              Padding(
                padding: const EdgeInsets.only(right: 8),
                child: IconButton.filled(
                  key: const Key('save_article_button'),
                  onPressed: _saving || widget.preview ? null : _submit,
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.green.shade700,
                    foregroundColor: Colors.white,
                  ),
                  icon: _saving
                      ? const SizedBox(
                          width: 18,
                          height: 18,
                          child: CircularProgressIndicator(
                            strokeWidth: 2,
                            color: Colors.white,
                          ),
                        )
                      : const Icon(Icons.save_outlined),
                  tooltip: _deleteProduct
                      ? 'Guardar eliminación'
                      : 'Guardar artículo',
                ),
              ),
          ],
        ),
        backgroundColor: const Color(0xFFE6E6E6),
        body: SafeArea(
          child: SingleChildScrollView(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 32),
            child: Form(
              key: _formKey,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (_deleteProduct) ...[
                    const Text(
                      'Producto pendiente de eliminación. Guarda para confirmar o cancela para descartar el cambio.',
                      key: Key('product_pending_deletion'),
                    ),
                    const SizedBox(height: 12),
                  ],
                  if (!_deleteProduct) ...[
                    if (widget.preview) ...[
                      const Text('Artículo en modo de consulta.'),
                      const SizedBox(height: 12),
                    ],
                    _FormCard(
                      child: TextFormField(
                        key: const Key('article_name_field'),
                        controller: _nameController,
                        onChanged: (_) => setState(() {}),
                        enabled: !_saving && !widget.preview,
                        textInputAction: TextInputAction.next,
                        maxLength: 160,
                        decoration: const InputDecoration(
                          labelText: 'Nombre del artículo *',
                          hintText: 'Introduce el nombre del artículo',
                          border: InputBorder.none,
                          counterText: '',
                          prefixIcon: Icon(Icons.check_circle_outline),
                        ),
                        validator: _validateName,
                      ),
                    ),
                    const SizedBox(height: 12),
                    _FormCard(
                      child: DropdownButtonFormField<String>(
                        key: const Key('article_category_field'),
                        initialValue: _selectedCategoryId ?? _noCategoryValue,
                        decoration: const InputDecoration(
                          labelText: 'Categoría',
                          border: InputBorder.none,
                          prefixIcon: Icon(Icons.category_outlined),
                        ),
                        items: [
                          const DropdownMenuItem<String>(
                            value: _noCategoryValue,
                            child: Text('Sin categoría'),
                          ),
                          ...widget.categorias.map(
                            (categoria) => DropdownMenuItem<String>(
                              value: categoria.id,
                              child: Text(categoria.nombre),
                            ),
                          ),
                        ],
                        onChanged: _saving || widget.preview
                            ? null
                            : (value) {
                                setState(
                                  () => _selectedCategoryId =
                                      value == _noCategoryValue ? null : value,
                                );
                              },
                      ),
                    ),
                    const SizedBox(height: 12),
                    _SaleModeCard(
                      saleMode: _saleMode,
                      selectedUnit: _selectedSaleUnit,
                      enabled: !_saving && !widget.editing,
                      showUnitError: _showSaleUnitError,
                      onSelectMode: _selectSaleMode,
                      onSelectUnit: _selectSaleUnit,
                    ),
                    const SizedBox(height: 12),
                    if (!widget.editing)
                      SegmentedButton<_ArticleCreationMode>(
                        key: const Key('article_creation_mode_selector'),
                        segments: const [
                          ButtonSegment(
                            value: _ArticleCreationMode.simple,
                            label: Text('Sencillo'),
                          ),
                          ButtonSegment(
                            value: _ArticleCreationMode.advanced,
                            label: Text('Avanzado'),
                          ),
                        ],
                        selected: {_creationMode},
                        showSelectedIcon: false,
                        expandedInsets: EdgeInsets.zero,
                        onSelectionChanged: _saving || widget.editing
                            ? null
                            : (selection) =>
                                  _selectCreationMode(selection.single),
                      ),
                    const SizedBox(height: 12),
                    if (_creationMode == _ArticleCreationMode.simple)
                      _FormCard(
                        child: TextFormField(
                          key: const Key('article_price_field'),
                          controller: _priceController,
                          onChanged: (_) => setState(() {}),
                          enabled: !_saving && !widget.preview,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          inputFormatters: const [CurrencyInputFormatter()],
                          textInputAction: TextInputAction.done,
                          onFieldSubmitted: (_) => _submit(),
                          decoration: InputDecoration(
                            labelText: _priceLabel,
                            hintText: '0.00',
                            border: InputBorder.none,
                            prefixIcon: const Icon(Icons.attach_money),
                          ),
                          validator: _validatePrice,
                        ),
                      )
                    else
                      AdvancedVariantsSection(
                        variants: _advancedVariants ?? const [],
                        highlightedVariantId: widget.initialVariantId,
                        highlightedVariantKey: _initialVariantKey,
                        preview: widget.preview,
                        allowAdd: !widget.preview,
                        enabled: !_saving,
                        error: _variantListError,
                        onEdit: _editVariant,
                        onMoveUp: (index) => _moveVariant(index, index - 1),
                        onMoveDown: (index) => _moveVariant(index, index + 1),
                        onAdd: _addVariant,
                      ),
                  ],
                  if (_saveError != null) ...[
                    const SizedBox(height: 16),
                    Material(
                      color: colorScheme.errorContainer,
                      borderRadius: BorderRadius.circular(8),
                      child: Padding(
                        padding: const EdgeInsets.all(12),
                        child: Text(
                          _saveError!,
                          key: const Key('article_save_error'),
                          style: TextStyle(color: colorScheme.onErrorContainer),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  String? _validateName(String? value) {
    try {
      NombreProducto.fromInput(value ?? '');
      return null;
    } on ArgumentError catch (error) {
      return error.message?.toString() ?? 'Nombre inválido.';
    }
  }

  String? _validatePrice(String? value) {
    try {
      PrecioVenta.fromInput(value ?? '');
      return null;
    } on ArgumentError catch (error) {
      return error.message?.toString() ?? 'Precio inválido.';
    }
  }

  String get _priceLabel {
    final unit = _selectedSaleUnit;
    return _saleMode == SaleMode.measured && unit != null
        ? 'Precio de venta por 1 ${unit.simbolo} *'
        : 'Precio de venta *';
  }

  void _selectCreationMode(_ArticleCreationMode mode) {
    if (mode == _creationMode) return;
    FocusScope.of(context).unfocus();
    if (mode == _ArticleCreationMode.simple) {
      final variants = _advancedVariants ?? const [];
      final cannotRepresent =
          variants.length > 1 ||
          variants.any(
            (variant) =>
                NombreVariante.fromInput(variant.nombre).value != null ||
                CostoEstandar.fromInput(variant.costoEstandar) != null ||
                CodigoBarras.fromInput(variant.codigoBarras).value != null ||
                variant.seguimientoExistencias,
          );
      if (cannotRepresent) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'El modo Sencillo no puede representar las variantes o costos '
              'capturados.',
            ),
          ),
        );
        return;
      }
      if (variants.isNotEmpty) {
        _priceController.text = variants.first.precioVenta;
      }
    }
    setState(() {
      _creationMode = mode;
      _saveError = null;
      _variantListError = null;
      if (mode == _ArticleCreationMode.advanced) {
        final variants = _advancedVariants;
        if (variants == null || variants.isEmpty) {
          _advancedVariants = [
            ArticuloFormVarianteResult(
              nombre: null,
              precioVenta: _priceController.text,
              costoEstandar: null,
            ),
          ];
        } else if (variants.length == 1 &&
            variants.first.nombre == null &&
            variants.first.costoEstandar == null) {
          _advancedVariants = [
            variants.first.copyWith(precioVenta: _priceController.text),
          ];
        }
      }
    });
  }

  Future<void> _editVariant(int index) async {
    if (_saving) return;
    final variants = _advancedVariants;
    if (variants == null || index < 0 || index >= variants.length) return;
    final inventoryUnit =
        widget.unidadesVenta
            .where((unit) => unit.id == variants[index].inventoryUnitId)
            .firstOrNull ??
        _directInventoryUnit;
    if (inventoryUnit == null) {
      _showInventoryUnitRequired();
      return;
    }
    final result = await Navigator.of(context).push<VariantEditorResult>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (context) => VariantEditorScreen(
          initialValue: variants[index],
          preview: widget.preview,
          inventoryUnit: inventoryUnit,
          inventoryUnits: widget.unidadesVenta,
          inventoryResourceRepository: widget.inventoryResourceRepository,
          onCreateInventoryResource: widget.onCreateInventoryResource,
          onRegisterInventoryMovement: widget.onRegisterInventoryMovement,
          productName: _nameController.text.trim(),
          proveedorRepository: widget.proveedorRepository,
          appConfigController: widget.appConfigController,
          saleConfiguration: _saleConfiguration,
          canDelete: true,
          isLastVariant: variants.length == 1,
          existingNameKeys: _variantNameKeys(excludingIndex: index),
        ),
      ),
    );
    if (result == null || !mounted) return;
    setState(() {
      if (result.deleted) {
        variants.removeAt(index);
        _deleteProduct = variants.isEmpty;
      } else {
        variants[index] = result.value!;
      }
      _variantListError = null;
      _saveError = null;
    });
  }

  Future<void> _addVariant() async {
    if (_saving) return;
    final inventoryUnit = _directInventoryUnit;
    if (inventoryUnit == null) {
      _showInventoryUnitRequired();
      return;
    }
    final variants = _advancedVariants;
    if (variants != null &&
        variants.length == 1 &&
        _isEmptyVariantDraft(variants.first)) {
      await _editVariant(0);
      return;
    }
    final result = await Navigator.of(context).push<VariantEditorResult>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (context) => VariantEditorScreen(
          initialValue: null,
          inventoryUnit: inventoryUnit,
          inventoryUnits: widget.unidadesVenta,
          inventoryResourceRepository: widget.inventoryResourceRepository,
          onCreateInventoryResource: widget.onCreateInventoryResource,
          onRegisterInventoryMovement: widget.onRegisterInventoryMovement,
          productName: _nameController.text.trim(),
          proveedorRepository: widget.proveedorRepository,
          appConfigController: widget.appConfigController,
          saleConfiguration: _saleConfiguration,
          canDelete: false,
          existingNameKeys: _variantNameKeys(),
        ),
      ),
    );
    if (result?.value == null || !mounted) return;
    setState(() {
      (_advancedVariants ??= []).add(result!.value!);
      _variantListError = null;
      _saveError = null;
    });
  }

  void _moveVariant(int fromIndex, int toIndex) {
    if (_saving) return;
    final variants = _advancedVariants;
    if (variants == null ||
        fromIndex < 0 ||
        fromIndex >= variants.length ||
        toIndex < 0 ||
        toIndex >= variants.length ||
        fromIndex == toIndex) {
      return;
    }
    setState(() {
      final moved = variants.removeAt(fromIndex);
      variants.insert(toIndex, moved);
      _variantListError = null;
      _saveError = null;
    });
  }

  bool _isEmptyVariantDraft(ArticuloFormVarianteResult variant) {
    return (variant.nombre?.trim().isEmpty ?? true) &&
        variant.precioVenta.trim().isEmpty &&
        (variant.costoEstandar?.trim().isEmpty ?? true) &&
        (variant.codigoBarras?.trim().isEmpty ?? true) &&
        !variant.seguimientoExistencias &&
        !variant.usaReceta &&
        (variant.proveedores?.isEmpty ?? true) &&
        (variant.existenciaInicial?.trim().isEmpty ?? true);
  }

  Set<String> _variantNameKeys({int? excludingIndex}) {
    final keys = <String>{};
    final variants = _advancedVariants ?? const [];
    for (var index = 0; index < variants.length; index++) {
      if (index == excludingIndex) continue;
      final key = NombreVariante.fromInput(variants[index].nombre).nameKey;
      if (key != null) keys.add(key);
    }
    return keys;
  }

  List<UnidadInventario> get _fractionalSaleUnits => widget.unidadesVenta
      .where(
        (unit) =>
            unit.activa &&
            (unit.dimension == DimensionUnidad.mass ||
                unit.dimension == DimensionUnidad.volume),
      )
      .toList(growable: false);

  Future<void> _selectSaleMode() async {
    final selected = await showModalBottomSheet<SaleMode>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => _SaleModeBottomSheet(selected: _saleMode),
    );
    if (selected == null || selected == _saleMode || !mounted) return;
    if (_hasTrackedVariants) {
      _showTrackedVariantConfigurationWarning();
      return;
    }
    setState(() {
      _saleMode = selected;
      _showSaleUnitError = false;
      if (selected == SaleMode.unit) _selectedSaleUnit = null;
    });
  }

  Future<void> _selectSaleUnit() async {
    final units = _fractionalSaleUnits;
    final selected = await showModalBottomSheet<UnidadInventario>(
      context: context,
      showDragHandle: true,
      isScrollControlled: true,
      builder: (context) => _SaleUnitBottomSheet(
        units: units,
        selectedUnitId: _selectedSaleUnit?.id,
      ),
    );
    if (selected == null || !mounted) return;
    if (_hasTrackedVariants && selected.id != _selectedSaleUnit?.id) {
      _showTrackedVariantConfigurationWarning();
      return;
    }
    setState(() {
      _selectedSaleUnit = selected;
      _showSaleUnitError = false;
    });
  }

  Future<void> _requestDelete() async {
    if (_saving || !widget.editing || widget.preview) return;
    final initial = widget.initialValue!;
    final count = initial.variantes.length;
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Eliminar artículo'),
        content: Text(
          'Se eliminará "${initial.nombre}" y '
          '${count == 1 ? 'su variante' : 'sus $count variantes'}, '
          'incluidas sus recetas y las variantes inactivas. '
          'Se conservarán los recursos de inventario, las existencias y '
          'los movimientos. Esta acción no se puede deshacer.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('CANCELAR'),
          ),
          FilledButton(
            key: const Key('confirm_delete_article_button'),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('ELIMINAR'),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _submit(deleteProduct: true);
  }

  Future<void> _submit({bool deleteProduct = false}) async {
    if (_saving || widget.preview || widget.onSave == null) return;
    if (_deleteProduct || deleteProduct) {
      setState(() {
        _saving = true;
        _saveError = null;
      });
      try {
        // Un alta descartada no crea un producto ni un evento de borrado.
        if (widget.editing) {
          final initial = widget.initialValue!;
          await widget.onSave!(
            ArticuloFormResult(
              nombre: initial.nombre,
              variantes: const [],
              categoriaId: initial.categoriaId,
              saleConfiguration: initial.saleConfiguration,
              eliminarProducto: true,
            ),
          );
        }
        if (!mounted) return;
        setState(() => _canPop = true);
        await Future<void>.delayed(Duration.zero);
        if (mounted) Navigator.of(context).pop(true);
      } catch (_) {
        if (!mounted) return;
        setState(() {
          _saving = false;
          _saveError =
              'No se pudo eliminar el artículo. Vuelve a abrirlo e intenta de nuevo.';
        });
      }
      return;
    }
    final validFields = _formKey.currentState!.validate();
    final validSaleUnit =
        _saleMode == SaleMode.unit || _selectedSaleUnit != null;
    if (!validSaleUnit) setState(() => _showSaleUnitError = true);
    final variants = _creationMode == _ArticleCreationMode.simple
        ? [
            ArticuloFormVarianteResult.conProveedores(
              id: _advancedVariants?.firstOrNull?.id,
              proveedores: _advancedVariants?.firstOrNull?.proveedores,
              offerPriceMinor: _advancedVariants?.firstOrNull?.offerPriceMinor,
              offerPrice:
                  _advancedVariants?.firstOrNull?.offerPrice ??
                  const CambioExplicito.conservar(),
              currentSupplierId:
                  _advancedVariants?.firstOrNull?.currentSupplierId,
              targetStockAtomic:
                  _advancedVariants?.firstOrNull?.targetStockAtomic,
              currentSupplier:
                  _advancedVariants?.firstOrNull?.currentSupplier ??
                  const CambioExplicito.conservar(),
              targetStock:
                  _advancedVariants?.firstOrNull?.targetStock ??
                  const CambioExplicito.conservar(),
              minimumStockAtomic:
                  _advancedVariants?.firstOrNull?.minimumStockAtomic,
              minimumStock:
                  _advancedVariants?.firstOrNull?.minimumStock ??
                  const CambioExplicito.conservar(),
              nombre: null,
              precioVenta: _priceController.text,
              costoEstandar: null,
              // El modo Sencillo no captura código de barras; el bloqueo de
              // `_selectCreationMode` impide llegar aquí con uno puesto.
              codigoBarras: null,
            ),
          ]
        : List<ArticuloFormVarianteResult>.of(_advancedVariants ?? const []);
    final variantError = _validateVariants(variants);
    if (variantError != null) {
      setState(() => _variantListError = variantError);
    }
    if (!validFields || !validSaleUnit || variantError != null) return;

    final saleConfiguration = _saleConfiguration;
    setState(() {
      _saving = true;
      _saveError = null;
    });
    try {
      await widget.onSave!(
        ArticuloFormResult(
          nombre: _nameController.text,
          variantes: List.unmodifiable(variants),
          categoriaId: _selectedCategoryId,
          saleConfiguration: saleConfiguration,
        ),
      );
      if (!mounted) return;
      setState(() => _canPop = true);
      await Future<void>.delayed(Duration.zero);
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (!mounted) return;
      setState(() {
        _saving = false;
        _saveError = error is StateError
            ? error.message.toString()
            : 'No se pudo guardar el artículo.';
      });
    }
  }

  /// Una edición conserva la cantidad de referencia original del producto.
  SaleConfiguration get _saleConfiguration =>
      widget.initialValue?.saleConfiguration ??
      (_saleMode == SaleMode.unit
          ? const UnitSaleConfiguration()
          : MeasuredSaleConfiguration(
              saleUnitId: _selectedSaleUnit!.id,
              priceReferenceQuantityAtomic: _selectedSaleUnit!.factorAtomico,
            ));

  String? _validateVariants(List<ArticuloFormVarianteResult> variants) {
    if (variants.isEmpty) return 'Agrega al menos una variante.';
    final nameKeys = <String>{};
    for (final variant in variants) {
      try {
        final name = NombreVariante.fromInput(variant.nombre);
        PrecioVenta.fromInput(variant.precioVenta);
        CostoEstandar.fromInput(variant.costoEstandar);
        CodigoBarras.fromInput(variant.codigoBarras);
        if (variant.seguimientoExistencias) {
          final originalUnitId = widget.initialValue?.variantes
              .where((v) => v.id == variant.id && v.id != null)
              .firstOrNull
              ?.inventoryUnitId;
          final expectedUnitId = originalUnitId ?? _directInventoryUnit?.id;
          if (expectedUnitId == null ||
              variant.inventoryUnitId != expectedUnitId) {
            return 'La unidad del seguimiento no coincide con la forma de venta.';
          }
        }
        if (variant.seguimientoExistencias && variant.usaReceta) {
          return 'Una variante no puede usar seguimiento directo y receta simultáneamente.';
        }
        final nameKey = name.nameKey;
        if (nameKey != null && !nameKeys.add(nameKey)) {
          return 'Los nombres de variantes no pueden repetirse.';
        }
      } on ArgumentError catch (error) {
        return error.message?.toString() ?? 'Hay una variante inválida.';
      }
    }
    return null;
  }

  Future<void> _requestClose() async {
    if (_saving) return;
    if (widget.preview || !_hasChanges) {
      setState(() => _canPop = true);
      await Future<void>.delayed(Duration.zero);
      if (mounted) Navigator.of(context).pop(false);
      return;
    }

    final discard = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: const Text('Descartar cambios'),
        content: const Text('Hay datos sin guardar. ¿Quieres descartarlos?'),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: const Text('CONTINUAR EDITANDO'),
          ),
          FilledButton(
            key: const Key('discard_article_changes_button'),
            onPressed: () => Navigator.of(context).pop(true),
            child: const Text('DESCARTAR'),
          ),
        ],
      ),
    );
    if (discard != true || !mounted) return;
    setState(() => _canPop = true);
    await Future<void>.delayed(Duration.zero);
    if (mounted) Navigator.of(context).pop(false);
  }

  bool get _hasChanges {
    final initial = widget.initialValue;
    if (initial != null) {
      return _nameController.text != initial.nombre ||
          _selectedCategoryId != initial.categoriaId ||
          !_variantsMatch(_advancedVariants ?? const [], initial.variantes);
    }
    return _nameController.text.isNotEmpty ||
        _priceController.text.isNotEmpty ||
        _selectedCategoryId != null ||
        _saleMode != SaleMode.unit ||
        _creationMode != _ArticleCreationMode.simple ||
        (_advancedVariants?.any(
              (variant) =>
                  variant.nombre != null ||
                  variant.precioVenta.isNotEmpty ||
                  variant.costoEstandar != null ||
                  variant.codigoBarras != null ||
                  variant.seguimientoExistencias ||
                  variant.usaReceta ||
                  variant.existenciaInicial != null,
            ) ??
            false);
  }

  bool _variantsMatch(
    List<ArticuloFormVarianteResult> current,
    List<ArticuloFormVarianteResult> initial,
  ) {
    if (current.length != initial.length) return false;
    for (var index = 0; index < current.length; index++) {
      final a = current[index];
      final b = initial[index];
      if (a.id != b.id ||
          a.nombre != b.nombre ||
          a.precioVenta != b.precioVenta ||
          a.costoEstandar != b.costoEstandar ||
          a.codigoBarras != b.codigoBarras ||
          a.barcodeSource != b.barcodeSource ||
          a.offerPrice.establecer != b.offerPrice.establecer ||
          (a.offerPrice.establecer &&
              a.offerPrice.valor != b.offerPrice.valor) ||
          !listEquals(a.proveedores, b.proveedores) ||
          a.inventoryUnitId != b.inventoryUnitId ||
          a.existenciaInicial != b.existenciaInicial ||
          a.currentSupplierId != b.currentSupplierId ||
          a.targetStockAtomic != b.targetStockAtomic ||
          a.currentSupplier.establecer != b.currentSupplier.establecer ||
          (a.currentSupplier.establecer &&
              a.currentSupplier.valor != b.currentSupplier.valor) ||
          a.targetStock.establecer != b.targetStock.establecer ||
          (a.targetStock.establecer &&
              a.targetStock.valor != b.targetStock.valor) ||
          a.minimumStockAtomic != b.minimumStockAtomic ||
          a.minimumStock.establecer != b.minimumStock.establecer ||
          (a.minimumStock.establecer &&
              a.minimumStock.valor != b.minimumStock.valor) ||
          !listEquals(
            a.recipeComponents.map((c) => (c.resource.id, c.quantity)).toList(),
            b.recipeComponents.map((c) => (c.resource.id, c.quantity)).toList(),
          )) {
        return false;
      }
    }
    return true;
  }

  bool get _hasTrackedVariants =>
      _advancedVariants?.any(
        (variant) => variant.seguimientoExistencias || variant.usaReceta,
      ) ??
      false;

  UnidadInventario? get _directInventoryUnit {
    if (_saleMode == SaleMode.measured) return _selectedSaleUnit;
    for (final unit in widget.unidadesVenta) {
      if (unit.activa &&
          unit.dimension == DimensionUnidad.count &&
          unit.factorAtomico == 1) {
        return unit;
      }
    }
    return null;
  }

  void _showInventoryUnitRequired() {
    final message = _saleMode == SaleMode.measured
        ? 'Selecciona primero la unidad de venta.'
        : 'No existe una unidad activa de piezas para controlar existencias.';
    ScaffoldMessenger.of(
      context,
    ).showSnackBar(SnackBar(content: Text(message)));
  }

  void _showTrackedVariantConfigurationWarning() {
    ScaffoldMessenger.of(context).showSnackBar(
      const SnackBar(
        content: Text(
          'Retira la configuración de inventario de las variantes antes de '
          'cambiar la forma o unidad de venta.',
        ),
      ),
    );
  }
}

enum _ArticleCreationMode { simple, advanced }

class _FormCard extends StatelessWidget {
  const _FormCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Card(
      margin: EdgeInsets.zero,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(4)),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 4),
        child: child,
      ),
    );
  }
}

class _SaleModeCard extends StatelessWidget {
  const _SaleModeCard({
    required this.saleMode,
    required this.selectedUnit,
    required this.enabled,
    required this.showUnitError,
    required this.onSelectMode,
    required this.onSelectUnit,
  });

  final SaleMode saleMode;
  final UnidadInventario? selectedUnit;
  final bool enabled;
  final bool showUnitError;
  final VoidCallback onSelectMode;
  final VoidCallback onSelectUnit;

  @override
  Widget build(BuildContext context) {
    final measured = saleMode == SaleMode.measured;
    final errorColor = Theme.of(context).colorScheme.error;
    return _FormCard(
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          IntrinsicHeight(
            child: Row(
              children: [
                Expanded(
                  child: ListTile(
                    key: const Key('sale_mode_selector'),
                    enabled: enabled,
                    onTap: enabled ? onSelectMode : null,
                    leading: const Icon(Icons.sell_outlined),
                    title: Text(
                      measured ? 'Vender por fracción' : 'Vender por unidad',
                    ),
                    trailing: const Icon(Icons.arrow_drop_down),
                  ),
                ),
                if (measured) ...[
                  const VerticalDivider(width: 1),
                  InkWell(
                    key: const Key('sale_unit_selector'),
                    onTap: enabled ? onSelectUnit : null,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(minWidth: 88),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 12),
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              selectedUnit?.simbolo ?? 'Unidad',
                              style: TextStyle(
                                color: showUnitError && selectedUnit == null
                                    ? errorColor
                                    : null,
                              ),
                            ),
                            const Icon(Icons.arrow_drop_down),
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          if (measured && showUnitError && selectedUnit == null)
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
              child: Text(
                'Selecciona una unidad de venta.',
                key: const Key('sale_unit_error'),
                style: Theme.of(
                  context,
                ).textTheme.bodySmall?.copyWith(color: errorColor),
              ),
            ),
        ],
      ),
    );
  }
}

class _SaleModeBottomSheet extends StatelessWidget {
  const _SaleModeBottomSheet({required this.selected});

  final SaleMode selected;

  @override
  Widget build(BuildContext context) {
    return _SelectionBottomSheet<SaleMode>(
      title: 'Forma de venta',
      selected: selected,
      options: const [
        _SelectionOption(
          value: SaleMode.unit,
          key: Key('sale_mode_unit_option'),
          title: 'Vender por unidad',
          description: 'Vender como un conjunto o unidad fija.',
          icon: Icons.shopping_bag_outlined,
        ),
        _SelectionOption(
          value: SaleMode.measured,
          key: Key('sale_mode_measured_option'),
          title: 'Vender por fracción',
          description:
              'Vender a granel utilizando una unidad de medida, por ejemplo kg, g, L o ml.',
          icon: Icons.scale_outlined,
        ),
      ],
    );
  }
}

class _SaleUnitBottomSheet extends StatelessWidget {
  const _SaleUnitBottomSheet({
    required this.units,
    required this.selectedUnitId,
  });

  final List<UnidadInventario> units;
  final String? selectedUnitId;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              'Unidad de venta',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const SizedBox(height: 12),
            if (units.isEmpty)
              const Padding(
                padding: EdgeInsets.symmetric(vertical: 24),
                child: Text('No hay unidades activas de masa o volumen.'),
              )
            else
              ...units.map(
                (unit) => Card(
                  child: ListTile(
                    key: Key('sale_unit_option_${unit.code}'),
                    onTap: () => Navigator.of(context).pop(unit),
                    leading: const Icon(Icons.straighten),
                    title: Text(unit.nombre),
                    subtitle: Text(unit.simbolo),
                    trailing: unit.id == selectedUnitId
                        ? const Icon(Icons.check)
                        : null,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _SelectionBottomSheet<T> extends StatelessWidget {
  const _SelectionBottomSheet({
    required this.title,
    required this.selected,
    required this.options,
  });

  final String title;
  final T selected;
  final List<_SelectionOption<T>> options;

  @override
  Widget build(BuildContext context) {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 0, 16, 24),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(title, style: Theme.of(context).textTheme.titleLarge),
            const SizedBox(height: 12),
            ...options.map(
              (option) => Card(
                child: ListTile(
                  key: option.key,
                  onTap: () => Navigator.of(context).pop(option.value),
                  leading: Icon(option.icon),
                  title: Text(option.title),
                  subtitle: Text(option.description),
                  trailing: option.value == selected
                      ? const Icon(Icons.check)
                      : null,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SelectionOption<T> {
  const _SelectionOption({
    required this.value,
    required this.key,
    required this.title,
    required this.description,
    required this.icon,
  });

  final T value;
  final Key key;
  final String title;
  final String description;
  final IconData icon;
}
