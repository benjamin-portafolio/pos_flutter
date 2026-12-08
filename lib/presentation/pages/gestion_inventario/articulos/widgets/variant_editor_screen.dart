import 'package:get_it/get_it.dart';
import '../../../../../application/barcodes/barcode_generation_service.dart';
import '../../../../../application/barcodes/barcode_provenance_store.dart';
import 'current_supplier_selector.dart';
import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../../application/edicion_masiva/cambio_explicito.dart';
import '../../../../../application/config/app_config.dart';
import '../../../../../application/config/app_config_controller.dart';
import '../../../../../domain/articulos/proveedor_variante.dart';
import '../../../../../domain/articulos/sale_configuration.dart';
import '../../../../../domain/articulos/sale_mode.dart';
import '../../../../../domain/articulos/codigo_barras.dart';
import '../../../../../domain/articulos/costo_estandar.dart';
import '../../../../../domain/articulos/nombre_variante.dart';
import '../../../../../domain/articulos/precio_venta.dart';
import '../../../../../domain/inventario/inventory_quantity_codec.dart';
import '../../../../../domain/inventario/recurso_inventario_listado.dart';
import '../../../../../domain/inventario/unidad_inventario.dart';
import '../../../../../domain/repositories/recurso_inventario_repository.dart';
import '../../../../../domain/repositories/proveedor_repository.dart';
import '../../recursos/inventory_movement_screen.dart';
import '../../recursos/models/inventory_movement_draft.dart';
import '../../recursos/models/inventory_resource_form_result.dart';
import '../../recursos/widgets/inventory_quantity_input_formatter.dart';
import '../models/articulo_form_result.dart';
import '../models/recipe_component_form_result.dart';
import '../models/proveedor_precios_form_result.dart';
import '../models/proveedor_precio_input.dart';
import 'barcode_scanner_screen.dart';
import 'currency_input_formatter.dart';
import 'recipe_editor_screen.dart';
import 'variant_suppliers_editor_screen.dart';
import 'variant_suppliers_summary.dart';

class VariantEditorScreen extends StatefulWidget {
  const VariantEditorScreen({
    required this.initialValue,
    this.onSave,
    this.onGenerateBarcode,
    this.barcodeProvenance,
    this.preview = false,
    required this.canDelete,
    this.isLastVariant = false,
    required this.existingNameKeys,
    required this.inventoryUnit,
    this.inventoryUnits = const [],
    this.inventoryResourceRepository,
    this.onCreateInventoryResource,
    this.onRegisterInventoryMovement,
    this.productName,
    this.proveedorRepository,
    this.appConfigController,
    this.saleConfiguration = const UnitSaleConfiguration(),
    super.key,
  });

  final ArticuloFormVarianteResult? initialValue;

  /// Si se proporciona, confirma la operación local antes de cerrar. Sin este
  /// callback el editor conserva su comportamiento de borrador del artículo.
  final Future<void> Function(ArticuloFormVarianteResult result)? onSave;
  final Future<String> Function()? onGenerateBarcode;
  final BarcodeProvenanceStore? barcodeProvenance;
  final bool preview;
  final bool canDelete;
  final bool isLastVariant;
  final Set<String> existingNameKeys;
  final UnidadInventario inventoryUnit;
  final List<UnidadInventario> inventoryUnits;
  final RecursoInventarioRepository? inventoryResourceRepository;
  final Future<void> Function(InventoryResourceFormResult result)?
  onCreateInventoryResource;

  /// Registra un movimiento sobre el recurso ya vinculado de la variante. Es
  /// independiente del guardado del artículo y no transporta nombre ni unidad.
  final Future<void> Function(String inventoryItemId, InventoryMovementDraft)?
  onRegisterInventoryMovement;

  /// Nombre del artículo, para identificar el recurso en la pantalla de
  /// movimientos. Es texto de consulta, no un dato editable.
  final String? productName;
  final ProveedorRepository? proveedorRepository;
  final AppConfigController? appConfigController;
  final SaleConfiguration saleConfiguration;

  @override
  State<VariantEditorScreen> createState() => _VariantEditorScreenState();
}

class _VariantEditorScreenState extends State<VariantEditorScreen> {
  static const _saveColor = Color(0xFF4CAF50);
  static const _codec = InventoryQuantityCodec();

  final _formKey = GlobalKey<FormState>();
  late final TextEditingController _nameController;
  late final TextEditingController _barcodeController;
  late String _lastBarcodeText;
  late final TextEditingController _priceController;
  late final TextEditingController _offerController;
  late final String _initialOfferText;
  late final TextEditingController _costController;
  late final TextEditingController _initialStockController;
  late final TextEditingController _minimumStockController;
  late final String _initialMinimumStockText;
  late final TextEditingController _targetStockController;
  late final String _initialTargetStockText;
  String? _currentSupplierId;
  late bool _trackingInventory;
  late bool _recipeEnabled;
  late List<RecipeComponentFormResult> _recipeComponents;
  List<ProveedorVariante>? _suppliers;
  String? _recipeError;
  String? _barcodeError;
  StreamSubscription<RecursoInventarioListado?>? _linkedResourceSubscription;
  RecursoInventarioListado? _linkedResource;
  bool _saving = false;
  bool _barcodeBusy = false;
  bool _settingBarcode = false;
  String? _barcodeSource;
  String? _resolvedBarcode;
  BarcodeProvenanceStore? get _provenance =>
      widget.barcodeProvenance ??
      (GetIt.I.isRegistered<BarcodeProvenanceStore>()
          ? GetIt.I<BarcodeProvenanceStore>()
          : null);
  Future<String> Function()? get _generator =>
      widget.onGenerateBarcode ??
      (GetIt.I.isRegistered<BarcodeGenerationService>()
          ? GetIt.I<BarcodeGenerationService>().generate
          : null);
  bool _canPop = false;

  @override
  void initState() {
    super.initState();
    final initial = widget.initialValue;
    _watchLinkedResource(initial?.linkedInventoryItemId);
    _nameController = TextEditingController(text: initial?.nombre ?? '');
    _barcodeController = TextEditingController(
      text: initial?.codigoBarras ?? '',
    );
    _lastBarcodeText = _barcodeController.text;
    _barcodeSource = initial?.codigoBarras == null
        ? null
        : initial?.barcodeSource ?? 'unknown';
    _resolvedBarcode = initial?.codigoBarras;
    _priceController = TextEditingController(text: initial?.precioVenta ?? '');
    _initialOfferText = initial?.offerPrice.establecer == true
        ? initial!.offerPrice.valor ?? ''
        : initial?.offerPriceMinor == null
        ? ''
        : '${initial!.offerPriceMinor! ~/ 100}.${(initial.offerPriceMinor! % 100).toString().padLeft(2, '0')}';
    _offerController = TextEditingController(text: _initialOfferText);
    _costController = TextEditingController(text: initial?.costoEstandar ?? '');
    _initialStockController = TextEditingController(
      text: initial?.existenciaInicial ?? '',
    );
    _initialMinimumStockText = initial?.minimumStock.establecer == true
        ? initial!.minimumStock.valor ?? ''
        : initial?.minimumStockAtomic == null
        ? ''
        : _codec.formatAtomic(
            initial!.minimumStockAtomic!,
            widget.inventoryUnit,
          );
    _minimumStockController = TextEditingController(
      text: _initialMinimumStockText,
    );
    _initialTargetStockText = initial?.targetStock.establecer == true
        ? initial!.targetStock.valor ?? ''
        : initial?.targetStockAtomic == null
        ? ''
        : _codec.formatAtomic(
            initial!.targetStockAtomic!,
            widget.inventoryUnit,
          );
    _targetStockController = TextEditingController(
      text: _initialTargetStockText,
    );
    _currentSupplierId = initial?.currentSupplier.establecer == true
        ? initial!.currentSupplier.valor
        : initial?.currentSupplierId;
    _trackingInventory = initial?.seguimientoExistencias ?? false;
    _recipeComponents = List.of(initial?.recipeComponents ?? const []);
    _recipeEnabled = _recipeComponents.isNotEmpty;
    _suppliers = ProveedorVariante.canonical(initial?.proveedores);
    _priceController.addListener(_refreshCalculatedValues);
    _costController.addListener(_refreshCalculatedValues);
    _barcodeController.addListener(_clearBarcodeError);
  }

  /// Observa el recurso ya vinculado para mostrar su saldo vigente.
  ///
  /// El id viene del resultado del formulario de artículo: identifica el
  /// recurso, no es una intención de cambio. Sin enlace no hay nada que
  /// observar y la variante sigue capturando existencia inicial.
  void _watchLinkedResource(String? inventoryItemId) {
    final repository = widget.inventoryResourceRepository;
    if (inventoryItemId == null || repository == null) return;
    _linkedResourceSubscription = repository
        .watchRecursoPorId(inventoryItemId)
        .listen(
          (resource) {
            if (!mounted) return;
            setState(() => _linkedResource = resource);
          },
          onError: (Object error) {
            if (mounted) setState(() => _linkedResource = null);
          },
        );
  }

  @override
  void dispose() {
    _linkedResourceSubscription?.cancel();
    _priceController.removeListener(_refreshCalculatedValues);
    _costController.removeListener(_refreshCalculatedValues);
    _barcodeController.removeListener(_clearBarcodeError);
    _nameController.dispose();
    _barcodeController.dispose();
    _priceController.dispose();
    _offerController.dispose();
    _costController.dispose();
    _initialStockController.dispose();
    _minimumStockController.dispose();
    _targetStockController.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !(_saving || _barcodeBusy) || _canPop,
    child: AbsorbPointer(
      absorbing: _saving || _barcodeBusy,
      child: _buildEditor(context),
    ),
  );

  Widget _buildEditor(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Scaffold(
      key: const Key('variant_editor_screen'),
      backgroundColor: const Color(0xFFE6E6E6),
      appBar: AppBar(
        automaticallyImplyLeading: false,
        leading: IconButton(
          key: const Key('close_variant_editor_button'),
          onPressed: _saving ? null : () => Navigator.of(context).pop(),
          icon: const Icon(Icons.close),
          tooltip: 'Cerrar',
        ),
        titleSpacing: 0,
        title: Row(
          children: [
            Expanded(
              child: FilledButton(
                key: const Key('delete_variant_button'),
                onPressed: widget.canDelete && !widget.preview && !_saving
                    ? _confirmDelete
                    : null,
                style: FilledButton.styleFrom(
                  backgroundColor: colorScheme.error,
                  foregroundColor: colorScheme.onError,
                  disabledBackgroundColor: colorScheme.error.withValues(
                    alpha: 0.35,
                  ),
                  disabledForegroundColor: colorScheme.onError.withValues(
                    alpha: 0.85,
                  ),
                  minimumSize: const Size.fromHeight(44),
                ),
                child: const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text('ELIMINAR'),
                ),
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: FilledButton(
                key: const Key('save_variant_button'),
                onPressed: widget.preview || _saving ? null : _save,
                style: FilledButton.styleFrom(
                  backgroundColor: _saveColor,
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(44),
                ),
                child: _saving
                    ? const SizedBox.square(
                        dimension: 20,
                        child: CircularProgressIndicator(strokeWidth: 2),
                      )
                    : FittedBox(
                        fit: BoxFit.scaleDown,
                        child: Text(
                          widget.initialValue == null ? 'AGREGAR' : 'GUARDAR',
                        ),
                      ),
              ),
            ),
          ],
        ),
        actions: const [SizedBox(width: 8)],
      ),
      body: SafeArea(
        top: false,
        child: SingleChildScrollView(
          keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
          padding: const EdgeInsets.fromLTRB(12, 16, 12, 32),
          child: Form(
            key: _formKey,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _EditorCard(
                  child: TextFormField(
                    key: const Key('variant_name_field'),
                    controller: _nameController,
                    readOnly: widget.preview,
                    maxLength: 160,
                    textInputAction: TextInputAction.next,
                    decoration: const InputDecoration(
                      labelText: 'Nombre de la variante (opcional)',
                      hintText: 'Ej. 500 g, azul, grande',
                      counterText: '',
                      border: InputBorder.none,
                    ),
                    validator: _validateName,
                  ),
                ),
                const SizedBox(height: 12),
                _EditorCard(
                  child: Row(
                    key: const Key('variant_pricing_row'),
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _CompactMoneyField(
                          columnKey: const Key('variant_sale_price_column'),
                          fieldKey: const Key('variant_sale_price_field'),
                          label: 'Precio de venta *',
                          controller: _priceController,
                          readOnly: widget.preview,
                          textInputAction: TextInputAction.next,
                          validator: _validatePrice,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _CompactMoneyField(
                          columnKey: const Key('variant_offer_price_column'),
                          fieldKey: const Key('variant_offer_price_field'),
                          label: 'Precio de oferta',
                          inputFormatters: const [],
                          hintText: 'Sin oferta',
                          controller: _offerController,
                          readOnly: widget.preview,
                          textInputAction: TextInputAction.next,
                          validator: _validateOffer,
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _CompactMoneyField(
                          columnKey: const Key('variant_standard_cost_column'),
                          fieldKey: const Key('variant_standard_cost_field'),
                          label: 'Costo estándar',
                          controller: _costController,
                          readOnly: widget.preview,
                          signed: true,
                          textInputAction: TextInputAction.done,
                          validator: _validateCost,
                          onFieldSubmitted: (_) => _save(),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _CompactReadOnlyValue(
                          key: const Key('variant_margin_column'),
                          label: 'Margen estimado',
                          value: _estimatedMargin,
                          valueKey: const Key('variant_margin_value'),
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _EditorCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      CurrentSupplierSelector(
                        value: _currentSupplierId,
                        relations: _suppliers,
                        repository: widget.proveedorRepository,
                        onChanged: widget.preview
                            ? null
                            : _selectCurrentSupplier,
                      ),
                      const SizedBox(height: 12),
                      Text(
                        _currentSupplierId == null
                            ? 'Sin proveedor actual, el costo se guarda solo para la variante.'
                            : 'El costo estándar también se guardará como precio de compra del proveedor actual.',
                        key: const Key('variant_supplier_cost_hint'),
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      const SizedBox(height: 8),
                      Text(
                        _supplierPriceBasis,
                        style: Theme.of(context).textTheme.bodySmall,
                      ),
                      _buildSuppliers(),
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _EditorCard(
                  child: Column(
                    key: const Key('variant_barcode_card'),
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Row(
                        children: [
                          const Expanded(child: Text('¿Código de barras?')),
                          Tooltip(
                            message:
                                'Solo dígitos, hasta '
                                '${CodigoBarras.maxLength} caracteres. '
                                'Se guarda como texto para conservar los ceros '
                                'a la izquierda.',
                            child: Icon(
                              Icons.help_outline,
                              key: const Key('variant_barcode_help_icon'),
                              size: 20,
                              color: colorScheme.onSurfaceVariant,
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 8),
                      Row(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Expanded(
                            child: TextFormField(
                              key: const Key('variant_barcode_field'),
                              controller: _barcodeController,
                              readOnly: widget.preview,
                              keyboardType: TextInputType.number,
                              inputFormatters: [
                                FilteringTextInputFormatter.digitsOnly,
                              ],
                              textInputAction: TextInputAction.next,
                              decoration: const InputDecoration(
                                hintText: 'Ej. 750802876102',
                                counterText: '',
                                border: InputBorder.none,
                              ),
                              validator: _validateBarcode,
                            ),
                          ),
                          const SizedBox(width: 8),
                          Flexible(
                            child: FilledButton.tonal(
                              key: const Key('generate_barcode_button'),
                              onPressed:
                                  widget.preview ||
                                      _barcodeBusy ||
                                      _barcodeController.text.isNotEmpty ||
                                      _generator == null
                                  ? null
                                  : _generateBarcode,
                              child: const Text(
                                'GENERAR',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                          const SizedBox(width: 8),
                          // Flexible para que en pantallas angostas el botón
                          // en vez de desbordar la fila con el campo.
                          Flexible(
                            child: FilledButton.tonal(
                              key: const Key('scan_barcode_button'),
                              onPressed: widget.preview
                                  ? null
                                  : _openBarcodeScanner,
                              child: const Text(
                                'ESCANEAR',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                              ),
                            ),
                          ),
                        ],
                      ),
                      Text(
                        'Origen: ${switch (_barcodeSource) {
                          'generated' => 'Generado por el POS',
                          'scanned' => 'Escaneado',
                          'manual' => 'Captura manual',
                          'unknown' => 'Desconocido',
                          _ => 'Sin código',
                        }}',
                        key: const Key('variant_barcode_source'),
                      ),
                      if (_barcodeController.text.isNotEmpty && !widget.preview)
                        TextButton(
                          onPressed: _barcodeBusy || _generator == null
                              ? null
                              : () => _generateBarcode(replace: true),
                          child: const Text('REEMPLAZAR POR CÓDIGO GENERADO'),
                        ),
                      if (_barcodeError != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _barcodeError!,
                          key: const Key('variant_barcode_error'),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colorScheme.error),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _EditorCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      SwitchListTile(
                        key: const Key('variant_inventory_tracking_switch'),
                        contentPadding: EdgeInsets.zero,
                        value: _trackingInventory,
                        onChanged: widget.preview
                            ? null
                            : (value) => setState(() {
                                _trackingInventory = value;
                                if (!value) _initialStockController.clear();
                                if (value) {
                                  _recipeEnabled = false;
                                  _recipeError = null;
                                }
                              }),
                        title: const Text('Seguimiento de existencias'),
                        subtitle: Text(
                          'Cada variante usa un recurso directo en ${widget.inventoryUnit.simbolo}.',
                        ),
                        secondary: const Icon(Icons.inventory_2_outlined),
                      ),
                      if (_trackingInventory &&
                          (_linkedItemId != null || !widget.preview)) ...[
                        const Divider(),
                        if (_linkedItemId != null)
                          _buildLinkedInventoryResource()
                        else
                          _buildInitialStockField(),
                        const SizedBox(height: 12),
                        _buildMinimumStockField(),
                        TextFormField(
                          key: const Key('variant_target_stock_field'),
                          controller: _targetStockController,
                          readOnly: widget.preview,
                          keyboardType: const TextInputType.numberWithOptions(
                            decimal: true,
                          ),
                          decoration: InputDecoration(
                            labelText: 'Existencia objetivo',
                            suffixText: widget.inventoryUnit.simbolo,
                            helperText:
                                'Vacío desactiva la reposición. Cero es válido.',
                          ),
                          validator: _validateInitialStock,
                          onChanged: (_) => setState(() {}),
                        ),
                        if (_targetBelowMinimum)
                          const Text('El objetivo es menor que el mínimo.'),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 12),
                _EditorCard(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      CheckboxListTile(
                        key: const Key('variant_recipe_checkbox'),
                        contentPadding: EdgeInsets.zero,
                        value: _recipeEnabled,
                        onChanged:
                            widget.preview ||
                                widget.inventoryResourceRepository == null ||
                                widget.onCreateInventoryResource == null
                            ? null
                            : (value) => setState(() {
                                _recipeEnabled = value ?? false;
                                _recipeError = null;
                                if (_recipeEnabled) {
                                  _trackingInventory = false;
                                  _initialStockController.clear();
                                }
                              }),
                        title: const Text('Receta'),
                        subtitle: const Text(
                          'Define los recursos de inventario consumidos por esta variante.',
                        ),
                        secondary: const Icon(Icons.restaurant_menu_outlined),
                      ),
                      const SizedBox(height: 8),
                      FilledButton.icon(
                        key: const Key('manage_variant_recipe_button'),
                        onPressed: _recipeEnabled && !widget.preview
                            ? _openRecipeEditor
                            : null,
                        icon: const Icon(Icons.tune),
                        label: const Text('ADMINISTRAR LA RECETA'),
                      ),
                      if (_recipeError != null) ...[
                        const SizedBox(height: 8),
                        Text(
                          _recipeError!,
                          key: const Key('variant_recipe_error'),
                          style: Theme.of(context).textTheme.bodySmall
                              ?.copyWith(color: colorScheme.error),
                        ),
                      ],
                      if (_recipeEnabled && _recipeComponents.isNotEmpty) ...[
                        const SizedBox(height: 12),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final component in _recipeComponents)
                              Chip(
                                key: Key(
                                  'variant_recipe_component_${component.resource.id}',
                                ),
                                label: Text(
                                  '${component.quantity} '
                                  '${component.resource.unidadPredeterminada.simbolo} '
                                  '${component.resource.nombre}',
                                ),
                              ),
                          ],
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Recurso de inventario persistido y vinculado a la variante.
  String? get _linkedItemId => widget.initialValue?.linkedInventoryItemId;

  Widget _buildInitialStockField() {
    return TextFormField(
      key: const Key('variant_initial_stock_field'),
      controller: _initialStockController,
      keyboardType: const TextInputType.numberWithOptions(decimal: true),
      inputFormatters: [
        InventoryQuantityInputFormatter(widget.inventoryUnit.maximosDecimales),
      ],
      decoration: InputDecoration(
        labelText: 'Existencia inicial (opcional)',
        suffixText: widget.inventoryUnit.simbolo,
        helperText:
            'Se registrará como movimiento inicial; el saldo comienza en cero si queda vacío.',
        border: InputBorder.none,
      ),
      validator: _validateInitialStock,
    );
  }

  bool get _targetBelowMinimum {
    try {
      if (_targetStockController.text.trim().isEmpty ||
          _minimumStockController.text.trim().isEmpty) {
        return false;
      }
      return _codec.parseNonNegativeAtomic(
            _targetStockController.text,
            widget.inventoryUnit,
          ) <
          _codec.parseNonNegativeAtomic(
            _minimumStockController.text,
            widget.inventoryUnit,
          );
    } on FormatException {
      return false;
    }
  }

  Widget _buildMinimumStockField() => TextFormField(
    key: const Key('variant_minimum_stock_field'),
    controller: _minimumStockController,
    readOnly: widget.preview,
    keyboardType: TextInputType.numberWithOptions(
      decimal: widget.inventoryUnit.maximosDecimales > 0,
    ),
    inputFormatters: [
      InventoryQuantityInputFormatter(widget.inventoryUnit.maximosDecimales),
    ],
    decoration: InputDecoration(
      labelText: 'Existencia mínima',
      floatingLabelBehavior: FloatingLabelBehavior.always,
      suffixText: widget.inventoryUnit.simbolo,
      helperText: 'Vacío desactiva el aviso. Cero es válido.',
      border: InputBorder.none,
    ),
    validator: _validateInitialStock,
  );

  CambioExplicito<String?> get _minimumStockChange {
    if (!_trackingInventory) return const CambioExplicito.conservar();
    if (_minimumStockController.text == _initialMinimumStockText) {
      return widget.initialValue?.minimumStock ??
          const CambioExplicito.conservar();
    }
    final text = _minimumStockController.text.trim().replaceAll(',', '.');
    return CambioExplicito.establecer(text.isEmpty ? null : text);
  }

  /// Bloque de la variante con recurso ya vinculado: saldo vigente y acceso al
  /// registro de movimientos. No captura existencia inicial porque el recurso
  /// ya existe y su saldo lo mueven los eventos de inventario.
  Widget _buildLinkedInventoryResource() {
    final colorScheme = Theme.of(context).colorScheme;
    final resource = _linkedResource;
    final unit = resource?.unidadPredeterminada ?? widget.inventoryUnit;
    return Column(
      key: const Key('variant_linked_inventory_resource'),
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                'Existencia actual',
                style: Theme.of(context).textTheme.bodySmall,
              ),
            ),
            if (resource != null)
              Text(
                '${_codec.formatAtomic(resource.existenciaAtomica, unit)} '
                '${unit.simbolo}',
                key: const Key('variant_linked_inventory_balance'),
                style: Theme.of(context).textTheme.titleMedium,
              )
            else
              Text('—', key: const Key('variant_linked_inventory_balance')),
          ],
        ),
        if (!widget.preview) ...[
          const SizedBox(height: 8),
          FilledButton.icon(
            key: const Key('register_inventory_movement_button'),
            onPressed:
                widget.onRegisterInventoryMovement == null ||
                    widget.inventoryResourceRepository == null ||
                    resource == null
                ? null
                : _openInventoryMovement,
            icon: const Icon(Icons.swap_vert),
            label: const Text('REGISTRAR MOVIMIENTO'),
          ),
          const SizedBox(height: 8),
          Text(
            'El movimiento se registra de forma independiente y permanece aunque '
            'canceles el guardado de la variante.',
            key: const Key('variant_inventory_movement_note'),
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
              color: colorScheme.onSurfaceVariant,
            ),
          ),
        ],
      ],
    );
  }

  /// Abre el registro de movimientos del recurso vinculado.
  ///
  /// El saldo mostrado en el editor se refresca solo por la suscripción al
  /// recurso, así que al volver no hay que copiar nada a mano.
  Future<void> _openInventoryMovement() async {
    if (widget.preview) return;
    final repository = widget.inventoryResourceRepository;
    final inventoryItemId = _linkedItemId;
    final register = widget.onRegisterInventoryMovement;
    if (repository == null || inventoryItemId == null || register == null) {
      return;
    }
    await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => InventoryMovementScreen(
          repository: repository,
          inventoryItemId: inventoryItemId,
          resourceLabel: _resourceLabel,
          onRegister: (movement) => register(inventoryItemId, movement),
        ),
      ),
    );
  }

  /// Texto de consulta para identificar la variante en la pantalla de
  /// movimientos. No es un dato editable del recurso.
  String get _resourceLabel {
    final name = _nameController.text.trim();
    final product = widget.productName?.trim() ?? '';
    if (name.isEmpty) return product.isEmpty ? 'Variante' : product;
    return product.isEmpty ? name : '$product · $name';
  }

  Future<void> _confirmDelete() async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        key: const Key('delete_variant_dialog'),
        scrollable: true,
        icon: const Icon(Icons.delete_forever),
        title: Text(
          widget.isLastVariant
              ? '¿Eliminar la última variante y el producto?'
              : '¿Eliminar esta variante?',
        ),
        content: Text(
          '${widget.isLastVariant ? 'También se eliminará el producto. ' : ''}'
          'Se conservarán los registros que tengan dependencias para mantener el historial. '
          'El cambio se aplicará al guardar el artículo.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(context, false),
            child: const Text('NO'),
          ),
          TextButton(
            key: const Key('confirm_delete_variant_button'),
            onPressed: () => Navigator.pop(context, true),
            child: const Text('ELIMINAR'),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      Navigator.of(context).pop(const VariantEditorResult.deleted());
    }
  }

  String? _validateName(String? value) {
    try {
      final name = NombreVariante.fromInput(value);
      final nameKey = name.nameKey;
      if (nameKey != null && widget.existingNameKeys.contains(nameKey)) {
        return 'Ya existe una variante con este nombre.';
      }
      return null;
    } on ArgumentError catch (error) {
      return error.message?.toString() ?? 'Nombre inválido.';
    }
  }

  String? _validateBarcode(String? value) {
    try {
      CodigoBarras.fromInput(value);
      return null;
    } on ArgumentError catch (error) {
      return error.message?.toString() ?? 'Código de barras inválido.';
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

  String? _validateOffer(String? value) {
    if (value == null || value.trim().isEmpty) return null;
    try {
      final offer = PrecioVenta.fromInput(value).unidadMenor;
      final normal = PrecioVenta.fromInput(_priceController.text).unidadMenor;
      return offer > normal
          ? 'La oferta no puede superar el precio normal.'
          : null;
    } on ArgumentError catch (error) {
      return error.message?.toString() ?? 'Oferta inválida.';
    }
  }

  CambioExplicito<String?> get _offerChange {
    if (_offerController.text == _initialOfferText) {
      return widget.initialValue?.offerPrice ??
          const CambioExplicito.conservar();
    }
    final text = _offerController.text.trim().replaceAll(',', '.');
    return CambioExplicito.establecer(text.isEmpty ? null : text);
  }

  String? _validateCost(String? value) {
    try {
      if (CostoEstandar.fromInput(value) == null &&
          _currentSupplierId != null) {
        return 'Captura el costo de compra para el proveedor actual.';
      }
      return null;
    } on ArgumentError catch (error) {
      return error.message?.toString() ?? 'Costo inválido.';
    }
  }

  String? _validateInitialStock(String? value) {
    if (!_trackingInventory || value == null || value.trim().isEmpty) {
      return null;
    }
    try {
      const InventoryQuantityCodec().parseNonNegativeAtomic(
        value,
        widget.inventoryUnit,
      );
      return null;
    } on FormatException catch (error) {
      return error.message;
    }
  }

  Future<void> _save() async {
    if (widget.preview || _saving || _barcodeBusy) return;
    _fillCostFromCurrentSupplier();
    if (!(_formKey.currentState?.validate() ?? false)) return;
    if (_recipeEnabled && _recipeComponents.isEmpty) {
      setState(() {
        _recipeError = 'Agrega al menos un componente con cantidad positiva.';
      });
      return;
    }
    setState(() => _saving = true);
    try {
      await _resolveSource(_barcodeSource);
    } catch (error) {
      if (mounted) {
        setState(() {
          _barcodeError = error.toString();
          _saving = false;
        });
      }
      return;
    }
    if (!mounted) return;
    final name = NombreVariante.fromInput(_nameController.text);
    final value = ArticuloFormVarianteResult.conProveedores(
      id: widget.initialValue?.id,
      proveedores: _suppliersForSave(),
      nombre: name.value,
      precioVenta: _priceController.text.trim().replaceAll(',', '.'),
      costoEstandar: CostoEstandar.fromInput(_costController.text) == null
          ? null
          : _costController.text.trim().replaceAll(',', '.'),
      codigoBarras: CodigoBarras.fromInput(_barcodeController.text).value,
      barcodeSource: _barcodeSource,
      inventoryUnitId: _trackingInventory ? widget.inventoryUnit.id : null,
      offerPriceMinor: widget.initialValue?.offerPriceMinor,
      offerPrice: _offerChange,
      currentSupplierId: widget.initialValue?.currentSupplierId,
      targetStockAtomic: widget.initialValue?.targetStockAtomic,
      currentSupplier:
          _currentSupplierId == widget.initialValue?.currentSupplierId &&
              widget.initialValue?.currentSupplier.establecer != true
          ? const CambioExplicito.conservar()
          : CambioExplicito.establecer(_currentSupplierId),
      targetStock: !_trackingInventory
          ? const CambioExplicito.conservar()
          : _targetStockController.text == _initialTargetStockText
          ? widget.initialValue?.targetStock ??
                const CambioExplicito.conservar()
          : CambioExplicito.establecer(
              _targetStockController.text.trim().isEmpty
                  ? null
                  : _targetStockController.text.trim(),
            ),
      minimumStockAtomic: widget.initialValue?.minimumStockAtomic,
      minimumStock: _minimumStockChange,
      existenciaInicial:
          _trackingInventory &&
              _linkedItemId == null &&
              _initialStockController.text.trim().isNotEmpty
          ? _initialStockController.text.trim().replaceAll(',', '.')
          : null,
      // La identidad del recurso vinculado sobrevive al guardado del
      // artículo: no es un cambio, solo evita perder el enlace al reconstruir
      // el resultado de la variante.
      linkedInventoryItemId: _linkedItemId,
      recipeComponents: _recipeEnabled
          ? List.unmodifiable(_recipeComponents)
          : const [],
    );
    final onSave = widget.onSave;
    if (onSave == null) {
      setState(() {
        _saving = false;
        _canPop = true;
      });
      await Future<void>.delayed(Duration.zero);
      if (!mounted) return;
      Navigator.of(context).pop(VariantEditorResult.saved(value));
      return;
    }
    FocusScope.of(context).unfocus();
    setState(() => _saving = true);
    try {
      await onSave(value);
      if (!mounted) return;
      setState(() => _canPop = true);
      // PopScope debe reconstruirse antes del cierre programático.
      await Future<void>.delayed(Duration.zero);
      if (mounted) Navigator.of(context).pop(VariantEditorResult.saved(value));
    } catch (error) {
      if (!mounted) return;
      setState(() => _saving = false);
      final message = switch (error) {
        StateError() => error.message,
        ArgumentError() => error.message?.toString(),
        FormatException() => error.message,
        _ => null,
      };
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            message ?? 'No se pudo guardar la variante. Intenta de nuevo.',
          ),
        ),
      );
    }
  }

  Widget _buildSuppliers() {
    final repository = widget.proveedorRepository;
    final config = widget.appConfigController;
    if (repository == null || config == null) return const SizedBox.shrink();
    return StreamBuilder<AppConfig>(
      stream: config.changes,
      initialData: config.config,
      builder: (context, snapshot) {
        if (!snapshot.hasData) return const SizedBox.shrink();
        return Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              VariantSuppliersSummary(
                repository: repository,
                proveedores: _alternativeSuppliers,
              ),
              if (!widget.preview) ...[
                TextButton.icon(
                  key: const Key('manage_variant_suppliers_button'),
                  onPressed: _openSuppliersEditor,
                  icon: const Icon(Icons.local_shipping_outlined),
                  label: Text(
                    'Otros proveedores (${_alternativeSuppliers.length})',
                  ),
                ),
              ],
            ],
          ),
        );
      },
    );
  }

  String get _supplierPriceBasis {
    final sale = widget.saleConfiguration;
    if (sale.mode == SaleMode.unit) {
      return 'Precio por una unidad vendible de esta presentación.';
    }
    final unit =
        widget.inventoryUnits
            .where((u) => u.id == sale.saleUnitId)
            .firstOrNull ??
        widget.inventoryUnit;
    return 'Precio por ${_codec.formatAtomic(sale.priceReferenceQuantityAtomic!, unit)} ${unit.simbolo}.';
  }

  List<ProveedorVariante> get _alternativeSuppliers => [
    for (final relation in _suppliers ?? <ProveedorVariante>[])
      if (relation.proveedorId != _currentSupplierId) relation,
  ];

  void _selectCurrentSupplier(String? id) {
    setState(() {
      _currentSupplierId = id;
      _fillCostFromCurrentSupplier();
    });
  }

  void _fillCostFromCurrentSupplier() {
    if (_currentSupplierId == null || _costController.text.trim().isNotEmpty) {
      return;
    }
    final quote = _suppliers
        ?.where((s) => s.proveedorId == _currentSupplierId)
        .firstOrNull;
    if (quote != null) {
      _costController.text = ProveedorPrecioInput.format(
        quote.precioInformadoMenor,
      );
    }
  }

  /// El borrador comparte un único costo con el proveedor actual. Los comandos
  /// existentes confirman ambos datos en el mismo evento de producto.
  List<ProveedorVariante>? _suppliersForSave() {
    final id = _currentSupplierId;
    final cost = CostoEstandar.fromInput(_costController.text)?.unidadMenor;
    if (id == null || cost == null) return _suppliers;
    final prior = _suppliers?.where((s) => s.proveedorId == id).firstOrNull;
    return ProveedorVariante.canonical([
      ..._alternativeSuppliers,
      if (prior?.precioInformadoMenor == cost)
        prior!
      else
        ProveedorVariante(
          proveedorId: id,
          precioInformadoMenor: cost,
          fechaInformadaMs: DateTime.now().toUtc().millisecondsSinceEpoch,
        ),
    ]);
  }

  Future<void> _openSuppliersEditor() async {
    final repository = widget.proveedorRepository;
    final config = widget.appConfigController;
    if (widget.preview || repository == null || config == null) {
      return;
    }
    final result = await Navigator.of(context).push<ProveedorPreciosFormResult>(
      MaterialPageRoute(
        fullscreenDialog: true,
        builder: (_) => VariantSuppliersEditorScreen(
          repository: repository,
          config: config,
          initialValue: _alternativeSuppliers,
          excludedSupplierId: _currentSupplierId,
          presentationLabel: _resourceLabel,
          priceBasis: _supplierPriceBasis,
        ),
      ),
    );
    if (result == null || !mounted) {
      return;
    }
    setState(
      () => _suppliers = ProveedorVariante.canonical([
        for (final relation in _suppliers ?? <ProveedorVariante>[])
          if (relation.proveedorId == _currentSupplierId) relation,
        ...result.proveedores,
      ]),
    );
  }

  Future<void> _openRecipeEditor() async {
    final repository = widget.inventoryResourceRepository;
    final onCreate = widget.onCreateInventoryResource;
    if (repository == null || onCreate == null) return;
    final result = await Navigator.of(context)
        .push<List<RecipeComponentFormResult>>(
          MaterialPageRoute(
            fullscreenDialog: true,
            builder: (_) => RecipeEditorScreen(
              repository: repository,
              units: widget.inventoryUnits,
              initialValue: _recipeComponents,
              onCreateInventoryResource: onCreate,
            ),
          ),
        );
    if (result == null || !mounted) return;
    setState(() {
      _recipeComponents = List.of(result);
      _recipeError = null;
    });
  }

  void _refreshCalculatedValues() => setState(() {});

  String _barcodeMessage(Object error) => switch (error) {
    ArgumentError() => error.message?.toString() ?? 'Código inválido.',
    StateError() => error.message,
    FormatException() => error.message,
    _ => 'No se pudo generar o validar el código. Intenta de nuevo.',
  };

  void _clearBarcodeError() {
    // Selection/focus changes are not a new capture or a provenance change.
    if (_lastBarcodeText == _barcodeController.text) return;
    _lastBarcodeText = _barcodeController.text;
    if (_settingBarcode) return;
    final code = _barcodeController.text.trim();
    setState(() {
      _barcodeError = null;
      _barcodeSource = code.isEmpty ? null : 'manual';
    });
    try {
      CodigoBarras.fromInput(code);
    } on ArgumentError {
      return;
    }
    unawaited(
      _resolveSource(_barcodeSource).catchError((Object error) {
        if (mounted && _barcodeController.text.trim() == code) {
          setState(() => _barcodeError = _barcodeMessage(error));
        }
      }),
    );
  }

  Future<void> _resolveSource(String? source) async {
    final code = CodigoBarras.fromInput(_barcodeController.text).value;
    final resolved =
        await _provenance?.resolve(
          code,
          source,
          previousCode: widget.initialValue?.codigoBarras,
          previousSource:
              widget.initialValue?.barcodeSource ??
              (widget.initialValue?.codigoBarras == null ? null : 'unknown'),
        ) ??
        (code == null
            ? null
            : code == _resolvedBarcode && _barcodeSource == 'generated'
            ? 'generated'
            : source ?? 'unknown');
    if (!mounted ||
        CodigoBarras.fromInput(_barcodeController.text).value != code) {
      return;
    }
    setState(() {
      _barcodeSource = resolved;
      _resolvedBarcode = code;
    });
  }

  Future<bool> _confirmBarcodeReplacement() async =>
      await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('¿Reemplazar código de barras?'),
          content: const Text(
            'El código anterior dejará de identificar esta variante. Los códigos generados consumidos no se reutilizan.',
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('CANCELAR'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('REEMPLAZAR'),
            ),
          ],
        ),
      ) ??
      false;

  Future<void> _generateBarcode({bool replace = false}) async {
    if (_barcodeBusy || _saving || _generator == null) return;
    setState(() => _barcodeBusy = true);
    try {
      if (_barcodeController.text.isNotEmpty &&
          (!replace || !await _confirmBarcodeReplacement())) {
        return;
      }
      final code = await _generator!();
      if (!mounted) return;
      _settingBarcode = true;
      _barcodeController.text = code;
      _settingBarcode = false;
      setState(() {
        _barcodeSource = 'generated';
        _resolvedBarcode = code;
        _barcodeError = null;
      });
    } catch (error) {
      if (mounted) setState(() => _barcodeError = _barcodeMessage(error));
    } finally {
      if (mounted) setState(() => _barcodeBusy = false);
    }
  }

  Future<void> _openBarcodeScanner() async {
    if (_barcodeBusy || _saving) return;
    setState(() => _barcodeBusy = true);
    try {
      final barcode = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          fullscreenDialog: true,
          builder: (_) => const BarcodeScannerScreen(),
        ),
      );
      if (barcode == null || !mounted) return;
      final code = CodigoBarras.fromInput(barcode).value;
      if (code == null) return;
      if (_barcodeController.text.isNotEmpty &&
          _barcodeController.text != code &&
          !await _confirmBarcodeReplacement()) {
        return;
      }
      if (!mounted) return;
      final same = code == _resolvedBarcode;
      _settingBarcode = true;
      _barcodeController.text = code;
      _settingBarcode = false;
      await _resolveSource(
        same && _barcodeSource == 'generated' ? 'generated' : 'scanned',
      );
    } catch (error) {
      if (mounted) setState(() => _barcodeError = _barcodeMessage(error));
    } finally {
      if (mounted) setState(() => _barcodeBusy = false);
    }
  }

  String get _estimatedMargin {
    try {
      final sale = PrecioVenta.fromInput(_priceController.text).unidadMenor;
      final cost = CostoEstandar.fromInput(_costController.text)?.unidadMenor;
      if (cost == null) return '—';

      final numerator = BigInt.from(sale - cost) * BigInt.from(10000);
      final denominator = BigInt.from(sale);
      final negative = numerator.isNegative;
      final absolute = numerator.abs();
      final rounded = (absolute + denominator ~/ BigInt.from(2)) ~/ denominator;
      final hundredths = negative ? -rounded : rounded;
      final sign = hundredths.isNegative ? '-' : '';
      final digits = hundredths.abs().toString().padLeft(3, '0');
      final whole = digits.substring(0, digits.length - 2);
      final decimals = digits.substring(digits.length - 2);
      final trimmedDecimals = decimals.replaceFirst(RegExp(r'0+$'), '');
      return trimmedDecimals.isEmpty
          ? '$sign$whole %'
          : '$sign$whole.$trimmedDecimals %';
    } on ArgumentError {
      return '—';
    }
  }
}

class VariantEditorResult {
  const VariantEditorResult.saved(this.value) : deleted = false;

  const VariantEditorResult.deleted() : value = null, deleted = true;

  final ArticuloFormVarianteResult? value;
  final bool deleted;
}

class _EditorCard extends StatelessWidget {
  const _EditorCard({required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    return Material(
      color: Theme.of(context).colorScheme.surface,
      elevation: 1,
      borderRadius: BorderRadius.circular(4),
      child: Padding(padding: const EdgeInsets.all(16), child: child),
    );
  }
}

class _CompactMoneyField extends StatelessWidget {
  const _CompactMoneyField({
    required this.columnKey,
    required this.fieldKey,
    required this.label,
    required this.controller,
    required this.textInputAction,
    required this.validator,
    this.hintText = '0.00',
    this.inputFormatters = const [CurrencyInputFormatter()],
    this.signed = false,
    this.readOnly = false,
    this.onFieldSubmitted,
  });

  final Key columnKey;
  final Key fieldKey;
  final String label;
  final TextEditingController controller;
  final TextInputAction textInputAction;
  final FormFieldValidator<String> validator;
  final String hintText;
  final List<TextInputFormatter> inputFormatters;
  final bool signed;
  final bool readOnly;
  final ValueChanged<String>? onFieldSubmitted;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Column(
      key: columnKey,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, maxLines: 2, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 6),
        TextFormField(
          key: fieldKey,
          controller: controller,
          readOnly: readOnly,
          keyboardType: TextInputType.numberWithOptions(
            decimal: true,
            signed: signed,
          ),
          inputFormatters: inputFormatters,
          textInputAction: textInputAction,
          decoration: InputDecoration(
            hintText: hintText,
            isDense: true,
            filled: true,
            fillColor: colorScheme.surfaceContainerHighest,
            border: const OutlineInputBorder(borderSide: BorderSide.none),
            enabledBorder: const OutlineInputBorder(
              borderSide: BorderSide.none,
            ),
            errorMaxLines: 3,
          ),
          validator: validator,
          onFieldSubmitted: onFieldSubmitted,
        ),
      ],
    );
  }
}

class _CompactReadOnlyValue extends StatelessWidget {
  const _CompactReadOnlyValue({
    required this.label,
    required this.value,
    required this.valueKey,
    super.key,
  });

  final String label;
  final String value;
  final Key valueKey;

  @override
  Widget build(BuildContext context) {
    final colorScheme = Theme.of(context).colorScheme;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(label, maxLines: 2, style: Theme.of(context).textTheme.bodySmall),
        const SizedBox(height: 6),
        Container(
          constraints: const BoxConstraints(minHeight: 48),
          alignment: Alignment.centerLeft,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: colorScheme.surfaceContainerHighest,
            borderRadius: BorderRadius.circular(4),
          ),
          child: Text(value, key: valueKey),
        ),
      ],
    );
  }
}
