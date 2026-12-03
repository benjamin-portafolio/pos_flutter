import 'pedidos/supplier_orders_screen.dart';
import '../../../domain/repositories/supplier_order_repository.dart';
import '../../../application/commands/inventario/eliminar_recurso_inventario_command.dart';
import '../../../application/config/app_config.dart';
import '../../../application/config/app_config_controller.dart';
import '../../../application/commands/proveedores/crear_proveedor_command.dart';
import '../../../application/commands/proveedores/editar_proveedor_command.dart';
import '../../../application/commands/proveedores/proveedor_command_service.dart';
import '../../../domain/proveedores/proveedor.dart';
import '../../../domain/repositories/proveedor_repository.dart';
import 'proveedores/inventory_suppliers_tab.dart';
import 'proveedores/proveedor_form_screen.dart';
import '../../../application/import/articulo_import_batch_service.dart';
import 'articulos/models/articulo_preview_form.dart';
import 'articulos/inventory_barcode_flow_screen.dart';
import 'articulos/inventory_barcode_search.dart';
import 'dart:async';

import 'package:flutter/material.dart';

import '../../../application/commands/categorias/categoria_command_service.dart';
import '../../../application/commands/categorias/crear_categoria_command.dart';
import '../../../application/commands/inventario/crear_recurso_inventario_command.dart';
import '../../../application/commands/inventario/editar_recurso_inventario_command.dart';
import '../../../application/commands/inventario/registrar_movimiento_inventario_command.dart';
import '../../../application/commands/categorias/editar_categoria_command.dart';
import '../../../application/commands/categorias/eliminar_categoria_command.dart';
import '../../../application/commands/categorias/mover_categoria_command.dart';
import '../../../application/commands/articulos/producto_command_service.dart';
import '../../../application/commands/inventario/inventory_command_service.dart';
import '../../../core/di/injection.dart';
import '../../../domain/categorias/categoria.dart';
import '../../../domain/categorias/direccion_movimiento_categoria.dart';
import '../../../domain/inventario/unidad_inventario.dart';
import '../../../domain/inventario/recurso_inventario_listado.dart';
import '../../../domain/repositories/categoria_repository.dart';
import '../../../domain/repositories/margen_promedio_repository.dart';
import '../../../domain/repositories/producto_repository.dart';
import '../../../domain/repositories/recurso_inventario_repository.dart';
import '../../../domain/repositories/unidad_inventario_repository.dart';
import 'articulos/article_form_screen.dart';
import 'articulos/inventory_articles_tab.dart';
import 'articulos/models/articulo_form_result.dart';
import 'articulos/models/articulo_form_command.dart';
import 'categorias/category_form_screen.dart';
import 'categorias/inventory_categories_tab.dart';
import 'categorias/models/categoria_form_result.dart';
import 'categorias/models/delete_category_product_action.dart';
import 'categorias/models/linked_category_products_summary.dart';
import 'categorias/widgets/category_destination_picker_dialog.dart';
import 'categorias/widgets/delete_category_dialog.dart';
import 'categorias/widgets/delete_category_options_dialog.dart';
import 'categorias/widgets/delete_category_products_confirmation_dialog.dart';
import 'carga_masiva/bulk_import_screen.dart';
import '../../../application/commands/edicion_masiva/edicion_masiva_command_service.dart';
import '../../../application/edicion_masiva/catalogo_edicion_masiva.dart';
import 'edicion_masiva/pantalla_edicion_masiva_por_tarea.dart';
import 'recursos/inventory_resource_form_screen.dart';
import 'recursos/inventory_resources_tab.dart';
import 'recursos/models/inventory_resource_form_result.dart';
import 'recursos/models/inventory_movement_draft.dart';
import 'widgets/inventory_add_options_bottom_sheet.dart';

class InventoryManagementScreen extends StatelessWidget {
  const InventoryManagementScreen({
    this.categoriaRepository,
    this.productoRepository,
    this.categoriaCommandService,
    this.productoCommandService,
    this.recursoInventarioRepository,
    this.unidadInventarioRepository,
    this.inventoryCommandService,
    this.proveedorRepository,
    this.proveedorCommandService,
    this.margenPromedioRepository,
    this.appConfigController,
    super.key,
  });

  final CategoriaRepository? categoriaRepository;
  final ProductoRepository? productoRepository;
  final CategoriaCommandService? categoriaCommandService;
  final ProductoCommandService? productoCommandService;
  final RecursoInventarioRepository? recursoInventarioRepository;
  final UnidadInventarioRepository? unidadInventarioRepository;
  final InventoryCommandService? inventoryCommandService;
  final ProveedorRepository? proveedorRepository;
  final ProveedorCommandService? proveedorCommandService;
  final MargenPromedioRepository? margenPromedioRepository;
  final AppConfigController? appConfigController;

  @override
  Widget build(BuildContext context) {
    final config =
        appConfigController ??
        (getIt.isRegistered<AppConfigController>()
            ? getIt<AppConfigController>()
            : null);
    return StreamBuilder<AppConfig>(
      stream: config?.changes,
      initialData: config?.config,
      builder: (context, snapshot) {
        final suppliersEnabled = snapshot.hasData;
        final margenRepository =
            margenPromedioRepository ??
            (getIt.isRegistered<MargenPromedioRepository>()
                ? getIt<MargenPromedioRepository>()
                : null);
        return DefaultTabController(
          key: ValueKey(suppliersEnabled),
          length: suppliersEnabled ? 4 : 3,
          child: _InventoryManagementBody(
            categoriaRepository:
                categoriaRepository ?? getIt<CategoriaRepository>(),
            productoRepository:
                productoRepository ?? getIt<ProductoRepository>(),
            categoriaCommandService: categoriaCommandService,
            productoCommandService: productoCommandService,
            recursoInventarioRepository:
                recursoInventarioRepository ??
                (getIt.isRegistered<RecursoInventarioRepository>()
                    ? getIt<RecursoInventarioRepository>()
                    : null),
            unidadInventarioRepository: unidadInventarioRepository,
            inventoryCommandService: inventoryCommandService,
            proveedoresEnabled: suppliersEnabled,
            config: config,
            proveedorCommandService: proveedorCommandService,
            margenPromedioRepository: margenRepository,
            proveedorRepository: suppliersEnabled
                ? proveedorRepository ??
                      (getIt.isRegistered<ProveedorRepository>()
                          ? getIt<ProveedorRepository>()
                          : null)
                : null,
          ),
        );
      },
    );
  }
}

class _InventoryManagementBody extends StatefulWidget {
  const _InventoryManagementBody({
    required this.categoriaRepository,
    required this.productoRepository,
    required this.categoriaCommandService,
    required this.productoCommandService,
    required this.recursoInventarioRepository,
    required this.unidadInventarioRepository,
    required this.inventoryCommandService,
    required this.proveedoresEnabled,
    required this.proveedorRepository,
    required this.proveedorCommandService,
    required this.margenPromedioRepository,
    required this.config,
  });

  final CategoriaRepository categoriaRepository;
  final ProductoRepository productoRepository;
  final CategoriaCommandService? categoriaCommandService;
  final ProductoCommandService? productoCommandService;
  final RecursoInventarioRepository? recursoInventarioRepository;
  final UnidadInventarioRepository? unidadInventarioRepository;
  final InventoryCommandService? inventoryCommandService;
  final bool proveedoresEnabled;
  final ProveedorRepository? proveedorRepository;
  final ProveedorCommandService? proveedorCommandService;
  final MargenPromedioRepository? margenPromedioRepository;
  final AppConfigController? config;

  @override
  State<_InventoryManagementBody> createState() =>
      _InventoryManagementBodyState();
}

class _InventoryManagementBodyState extends State<_InventoryManagementBody> {
  static const _searchDebounce = Duration(milliseconds: 200);

  final _searchController = TextEditingController();
  final _searchFocusNode = FocusNode();
  TabController? _tabController;
  Timer? _searchTimer;
  int _selectedTab = 0;
  bool _searchOpen = false;
  bool _deletingCategory = false;
  bool _scanningBarcode = false;
  String _appliedSearch = '';

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final controller = DefaultTabController.of(context);
    if (_tabController == controller) return;
    _tabController?.removeListener(_handleTabChange);
    _tabController = controller..addListener(_handleTabChange);
    _selectedTab = controller.index;
  }

  @override
  void dispose() {
    _searchTimer?.cancel();
    _tabController?.removeListener(_handleTabChange);
    _searchController.dispose();
    _searchFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final showingSearch = _selectedTab == 0 && _searchOpen;
    return Scaffold(
      appBar: AppBar(
        title: _selectedTab == 0 ? _buildSearchField() : _buildTitle(),
        centerTitle: true,
        actions: _buildAppBarActions(showingSearch),
        bottom: TabBar(
          isScrollable: MediaQuery.sizeOf(context).width < 600,
          tabAlignment: MediaQuery.sizeOf(context).width < 600
              ? TabAlignment.start
              : TabAlignment.fill,
          tabs: [
            const Tab(text: 'ARTÍCULOS'),
            const Tab(text: 'CATEGORÍA'),
            const Tab(text: 'RECURSOS'),
            if (widget.proveedoresEnabled) const Tab(text: 'PROVEEDORES'),
          ],
        ),
      ),
      body: TabBarView(
        children: [
          InventoryArticlesTab(
            proveedorRepository: widget.proveedorRepository,
            productoRepository: widget.productoRepository,
            categoriaRepository: widget.categoriaRepository,
            busqueda: _appliedSearch,
            onClearSearch: _clearSearch,
            onAddArticle: () => _openArticleForm(context),
            onOpenArticle: (article) =>
                _openArticlePreview(context, article.productoId),
          ),
          InventoryCategoriesTab(
            categoriaRepository: widget.categoriaRepository,
            margenPromedioRepository: widget.margenPromedioRepository,
            onEditCategory: (categoria) =>
                _openCategoryForm(context, categoria: categoria),
            onMoveCategory: (categoria, direccion) =>
                _moveCategory(context, categoria, direccion),
            onDeleteCategory: (categoria) =>
                _deleteCategory(context, categoria),
          ),
          if (widget.recursoInventarioRepository case final repository?)
            InventoryResourcesTab(
              repository: repository,
              onOpen: (resource) =>
                  _openInventoryResourceDetails(context, resource),
            )
          else
            const Center(
              key: Key('inventory_resources_unavailable'),
              child: Text('Recursos de inventario'),
            ),
          if (widget.proveedoresEnabled)
            if (widget.proveedorRepository case final repository?)
              InventorySuppliersTab(
                repository: repository,
                margenPromedioRepository: widget.margenPromedioRepository,
                onOpen: (supplier) =>
                    _openSupplierForm(context, proveedor: supplier),
                onAdd: () => _openSupplierForm(context),
              )
            else
              const Center(
                child: Text('No se pudieron cargar los proveedores.'),
              ),
        ],
      ),
      floatingActionButton: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (_selectedTab == 0) ...[
            FloatingActionButton.small(
              key: const Key('inventory_scan_barcode_button'),
              heroTag: 'inventory_scan_barcode',
              tooltip: 'Escanear código de barras',
              onPressed: _scanningBarcode ? null : () => _openBarcodeFlow(),
              child: const Icon(Icons.qr_code_scanner),
            ),
            const SizedBox(height: 12),
          ],
          FloatingActionButton(
            onPressed: () => _showAddOptions(context),
            tooltip: 'Agregar',
            child: const Icon(Icons.add),
          ),
        ],
      ),
    );
  }

  Widget _buildTitle() {
    return const Text('GESTIÓN DEL INVENTARIO');
  }

  Widget _buildSearchField() {
    return InventoryBarcodeSearch(
      labelText: _searchOpen ? null : 'GESTIÓN DEL INVENTARIO',
      controller: _searchController,
      focusNode: _searchFocusNode,
      enabled:
          !_scanningBarcode && !_openingArticlePreview && !_openingArticleForm,
      onChanged: _onSearchChanged,
      onRead: (code) => _openBarcodeFlow(initialCode: code),
    );
  }

  void _openOrders({String? supplierId}) {
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (ordersContext) => SupplierOrdersScreen(
          supplierId: supplierId,
          onConfigure: (product, variant) async {
            await _openArticlePreview(
              ordersContext,
              product,
              initialVariantId: variant,
            );
          },
        ),
      ),
    );
  }

  List<Widget> _buildAppBarActions(bool showingSearch) {
    if (_selectedTab != 0) return const [];
    if (showingSearch) {
      return [
        if (getIt.isRegistered<SupplierOrderRepository>())
          IconButton(
            tooltip: 'Pedidos a proveedores',
            onPressed: () => _openOrders(),
            icon: const Icon(Icons.shopping_cart_outlined),
          ),
        IconButton(
          key: const Key('close_article_search_button'),
          onPressed: _closeSearch,
          tooltip: 'Cerrar búsqueda',
          icon: const Icon(Icons.close),
        ),
      ];
    }
    return [
      if (getIt.isRegistered<SupplierOrderRepository>())
        IconButton(
          tooltip: 'Pedidos a proveedores',
          onPressed: () => _openOrders(),
          icon: const Icon(Icons.shopping_cart_outlined),
        ),
      IconButton(
        key: const Key('open_article_search_button'),
        onPressed: _openSearch,
        tooltip: 'Buscar',
        icon: const Icon(Icons.search),
      ),
    ];
  }

  void _handleTabChange() {
    final controller = _tabController;
    if (controller == null || controller.index == _selectedTab || !mounted) {
      return;
    }
    setState(() => _selectedTab = controller.index);
    if (_selectedTab != 0) {
      _searchFocusNode.unfocus();
    }
  }

  void _openSearch() {
    setState(() => _searchOpen = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _selectedTab == 0 &&
          ModalRoute.of(context)?.isCurrent == true) {
        _searchFocusNode.requestFocus();
      }
    });
  }

  void _closeSearch() {
    setState(() => _searchOpen = false);
  }

  void _onSearchChanged(String value) {
    _searchTimer?.cancel();
    _searchTimer = Timer(_searchDebounce, () {
      if (!mounted || value == _appliedSearch) return;
      setState(() => _appliedSearch = value);
    });
  }

  void _clearSearch() {
    _searchTimer?.cancel();
    _searchController.clear();
    if (_appliedSearch.isEmpty) return;
    setState(() => _appliedSearch = '');
  }

  void _showAddOptions(BuildContext context) {
    InventoryAddOptionsBottomSheet.show(
      context: context,
      onAddArticle: () => _openArticleForm(context),
      onAddCategory: () => _openCategoryForm(context),
      onAddInventoryResource: () => _openInventoryResourceForm(context),
      onBulkImport: () => _openBulkImport(context),
      onBulkEdit: () => _openBulkEdit(context),
      supplierAvailability: widget.config?.changes.map((config) => true),
      onAddSupplier: widget.proveedoresEnabled
          ? () => _openSupplierForm(context)
          : null,
    );
  }

  Future<void> _openSupplierForm(
    BuildContext context, {
    Proveedor? proveedor,
  }) async {
    final config = widget.config;
    if (config == null) return;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => ProveedorFormScreen(
          onOrders:
              proveedor == null ||
                  !getIt.isRegistered<SupplierOrderRepository>()
              ? null
              : () => _openOrders(supplierId: proveedor.id),
          config: config,
          proveedor: proveedor,
          onSave: (result) {
            final service =
                widget.proveedorCommandService ??
                getIt<ProveedorCommandService>();
            return proveedor == null
                ? service.crearProveedor(
                    CrearProveedorCommand(
                      nombre: result.nombre,
                      telefono: result.telefono,
                      notas: result.notas,
                    ),
                  )
                : service.editarProveedor(
                    EditarProveedorCommand(
                      base: proveedor,
                      nombre: result.nombre,
                      telefono: result.telefono,
                      notas: result.notas,
                    ),
                  );
          },
        ),
      ),
    );
    if (saved == true && context.mounted) {
      _tabController?.animateTo(3);
      ScaffoldMessenger.of(
        context,
      ).showSnackBar(const SnackBar(content: Text('Proveedor guardado.')));
    }
  }

  void _openBulkEdit(BuildContext context) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => PantallaEdicionMasivaPorTarea(
          catalogo: getIt<CatalogoEdicionMasiva>(),
          comando: getIt<EdicionMasivaCommandService>(),
          proveedorRepository: widget.proveedorRepository,
        ),
      ),
    );
  }

  /// La carga masiva abre su propia pantalla (D11): allí se baja la plantilla
  /// y se elige el archivo.
  void _openBulkImport(BuildContext context) {
    Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => BulkImportScreen(
          batchService: widget.productoCommandService == null
              ? null
              : ArticuloImportBatchService(
                  productoCommandService: widget.productoCommandService!,
                  unidadInventarioRepository:
                      widget.unidadInventarioRepository ??
                      getIt<UnidadInventarioRepository>(),
                ),
        ),
      ),
    );
  }

  Future<void> _openInventoryResourceForm(BuildContext context) async {
    try {
      final repository =
          widget.unidadInventarioRepository ??
          getIt<UnidadInventarioRepository>();
      final units = await repository.obtenerUnidadesActivas();
      if (!context.mounted) return;
      if (units.isEmpty) {
        throw StateError('No hay unidades activas.');
      }
      final saved = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => InventoryResourceFormScreen(
            units: units,
            onSave: _createInventoryResource,
          ),
        ),
      );
      if (saved == true && context.mounted) {
        _tabController?.animateTo(2);
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Recurso de inventario guardado.')),
        );
      }
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No se pudo abrir el alta del recurso de inventario.'),
        ),
      );
    }
  }

  Future<void> _createInventoryResource(InventoryResourceFormResult result) {
    final service =
        widget.inventoryCommandService ?? getIt<InventoryCommandService>();
    return service.crearRecurso(
      CrearRecursoInventarioCommand(
        nombre: result.nombre,
        defaultUnitId: result.unidad.id,
        quantityDeltaAtomic: result.quantityDeltaAtomic,
        movementReason: result.movementReason,
      ),
    );
  }

  Future<void> _registerInventoryMovement(
    String inventoryItemId,
    InventoryMovementDraft movement,
  ) {
    final service =
        widget.inventoryCommandService ?? getIt<InventoryCommandService>();
    return service.registrarMovimiento(
      RegistrarMovimientoInventarioCommand(
        inventoryItemId: inventoryItemId,
        movementType: movement.movementType,
        quantityDeltaAtomic: movement.quantityDeltaAtomic,
        movementReason: movement.reason,
      ),
    );
  }

  Future<void> _openInventoryResourceDetails(
    BuildContext context,
    RecursoInventarioListado resource,
  ) async {
    var deleted = false;
    final saved = await Navigator.of(context).push<bool>(
      MaterialPageRoute(
        builder: (_) => InventoryResourceFormScreen.edit(
          repository:
              widget.recursoInventarioRepository ??
              getIt<RecursoInventarioRepository>(),
          resource: resource,
          onSave: (result) => _editInventoryResource(resource, result),
          onDelete: () async {
            final service =
                widget.inventoryCommandService ??
                getIt<InventoryCommandService>();
            await service.eliminarRecurso(
              EliminarRecursoInventarioCommand(inventoryItemId: resource.id),
            );
            deleted = true;
          },
        ),
      ),
    );
    if (saved == true && context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            deleted
                ? 'Recurso de inventario eliminado.'
                : 'Recurso de inventario actualizado.',
          ),
        ),
      );
    }
  }

  Future<void> _editInventoryResource(
    RecursoInventarioListado resource,
    InventoryResourceFormResult result,
  ) {
    final service =
        widget.inventoryCommandService ?? getIt<InventoryCommandService>();
    return service.editarRecurso(
      EditarRecursoInventarioCommand(
        inventoryItemId: resource.id,
        nombre: result.nombre,
        movementType: result.movementType,
        quantityDeltaAtomic: result.quantityDeltaAtomic,
        movementReason: result.movementReason,
      ),
    );
  }

  bool _openingArticlePreview = false;
  bool _openingArticleForm = false;

  Future<void> _openBarcodeFlow({String? initialCode}) async {
    if (!mounted ||
        _scanningBarcode ||
        _openingArticlePreview ||
        _openingArticleForm ||
        _selectedTab != 0 ||
        ModalRoute.of(context)?.isCurrent != true) {
      return;
    }
    setState(() => _scanningBarcode = true);
    try {
      final message = await Navigator.of(context).push<String>(
        MaterialPageRoute(
          builder: (_) => InventoryBarcodeFlowScreen(
            initialCode: initialCode,
            repository: widget.productoRepository,
            assign: (command) =>
                (widget.productoCommandService ??
                        getIt<ProductoCommandService>())
                    .asignarCodigoBarrasVariante(command),
            createArticle: (flowContext, code) =>
                _openArticleForm(flowContext, initialBarcode: code),
            openArticle: (flowContext, productId, variantId) =>
                _openArticlePreview(
                  flowContext,
                  productId,
                  initialVariantId: variantId,
                ),
          ),
        ),
      );
      if (mounted && message != null) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(message)));
      }
    } finally {
      if (mounted) setState(() => _scanningBarcode = false);
    }
  }

  Future<bool> _openArticlePreview(
    BuildContext context,
    String productId, {
    String? initialVariantId,
  }) async {
    if (!mounted || _openingArticlePreview || _openingArticleForm) return false;
    setState(() => _openingArticlePreview = true);
    try {
      final detail = await widget.productoRepository.obtenerDetalle(productId);
      if (detail == null ||
          detail.variantes.isEmpty ||
          (initialVariantId != null &&
              !detail.variantes.any((v) => v.id == initialVariantId))) {
        throw StateError('El artículo ya no está disponible.');
      }
      final unitRepository =
          widget.unidadInventarioRepository ??
          getIt<UnidadInventarioRepository>();
      final categories = await widget.categoriaRepository.obtenerCategorias();
      final units = List<UnidadInventario>.of(
        await unitRepository.obtenerUnidadesActivas(),
      );
      final saleUnitId = detail.saleConfiguration.saleUnitId;
      if (saleUnitId != null && !units.any((unit) => unit.id == saleUnitId)) {
        final unit = await unitRepository.obtenerUnidadPorId(saleUnitId);
        if (unit == null) throw StateError('Unidad de venta no disponible.');
        units.add(unit);
      }
      final resourceRepository = widget.recursoInventarioRepository;
      final needsResources = detail.variantes.any(
        (variant) =>
            variant.inventoryItemId != null ||
            variant.componentesReceta.isNotEmpty,
      );
      final resources = needsResources
          ? await (resourceRepository ?? getIt<RecursoInventarioRepository>())
                .watchRecursos()
                .first
          : const <RecursoInventarioListado>[];
      for (final resource in resources) {
        final unit = resource.unidadPredeterminada;
        if (!units.any((candidate) => candidate.id == unit.id)) units.add(unit);
      }
      final initial = ArticuloPreviewForm.fromDetalle(detail, resources);
      if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) {
        return false;
      }
      await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => ArticleFormScreen(
            categorias: categories,
            unidadesVenta: units,
            initialValue: initial,
            initialVariantId: initialVariantId,
            proveedorRepository: widget.proveedorRepository,
            appConfigController: widget.config,
            inventoryResourceRepository:
                resourceRepository ??
                (getIt.isRegistered<RecursoInventarioRepository>()
                    ? getIt<RecursoInventarioRepository>()
                    : null),
            onCreateInventoryResource: _createInventoryResource,
            onRegisterInventoryMovement: _registerInventoryMovement,
            onSave: detail.lastEventId == null
                ? null
                : (result) {
                    final service =
                        widget.productoCommandService ??
                        getIt<ProductoCommandService>();
                    if (result.eliminarProducto) {
                      return service.eliminarArticulo(
                        productId: productId,
                        baseEventId: detail.lastEventId!,
                      );
                    }
                    return service.actualizarArticulo(
                      productId: productId,
                      baseEventId: detail.lastEventId!,
                      variantIds: result.variantes.map((v) => v.id).toList(),
                      command: result.toCommand(),
                    );
                  },
          ),
        ),
      );
      return true;
    } catch (_) {
      if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) {
        return false;
      }
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No se pudo cargar el detalle del artículo. Intenta de nuevo.',
          ),
        ),
      );
      return false;
    } finally {
      if (mounted) setState(() => _openingArticlePreview = false);
    }
  }

  Future<void> _openArticleForm(
    BuildContext context, {
    String? initialBarcode,
  }) async {
    if (!mounted || _openingArticleForm || _openingArticlePreview) return;
    setState(() => _openingArticleForm = true);
    try {
      final unitRepository =
          widget.unidadInventarioRepository ??
          (getIt.isRegistered<UnidadInventarioRepository>()
              ? getIt<UnidadInventarioRepository>()
              : null);
      final results = await Future.wait<Object>([
        widget.categoriaRepository.obtenerCategorias(),
        unitRepository?.obtenerUnidadesActivas() ?? Future.value(const []),
      ]);
      final categorias = results[0] as List<Categoria>;
      final unidades = (results[1] as List)
          .whereType<UnidadInventario>()
          .where((unit) => unit.activa)
          .toList(growable: false);
      if (!context.mounted || ModalRoute.of(context)?.isCurrent != true) return;
      final saved = await Navigator.of(context).push<bool>(
        MaterialPageRoute(
          builder: (_) => ArticleFormScreen(
            categorias: categorias,
            unidadesVenta: unidades,
            proveedorRepository: widget.proveedorRepository,
            appConfigController: widget.config,
            inventoryResourceRepository: widget.recursoInventarioRepository,
            onCreateInventoryResource: _createInventoryResource,
            onRegisterInventoryMovement: _registerInventoryMovement,
            initialBarcode: initialBarcode,
            onSave: _createArticle,
          ),
        ),
      );
      if (saved == true && context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Artículo guardado.')));
      }
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No se pudo abrir el alta de artículo.')),
      );
    } finally {
      if (mounted) setState(() => _openingArticleForm = false);
    }
  }

  Future<void> _createArticle(ArticuloFormResult result) {
    final service =
        widget.productoCommandService ?? getIt<ProductoCommandService>();
    return service.crearArticulo(result.toCommand());
  }

  Future<void> _openCategoryForm(
    BuildContext context, {
    Categoria? categoria,
  }) async {
    final result = await Navigator.of(context).push<CategoriaFormResult>(
      MaterialPageRoute(
        builder: (_) => CategoryFormScreen(
          initialValue: categoria == null
              ? null
              : CategoriaFormResult(
                  nombre: categoria.nombre,
                  color: categoria.color,
                ),
        ),
      ),
    );
    if (result == null || !context.mounted) return;

    try {
      final service =
          widget.categoriaCommandService ?? getIt<CategoriaCommandService>();
      if (categoria == null) {
        await service.crearCategoria(
          CrearCategoriaCommand(nombre: result.nombre, color: result.color),
        );
      } else {
        await service.editarCategoria(
          EditarCategoriaCommand(
            categoriaId: categoria.id,
            nombre: result.nombre,
            color: result.color,
          ),
        );
      }
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No se pudo guardar la categoría.')),
      );
    }
  }

  Future<void> _moveCategory(
    BuildContext context,
    Categoria categoria,
    DireccionMovimientoCategoria direccion,
  ) async {
    try {
      final service =
          widget.categoriaCommandService ?? getIt<CategoriaCommandService>();
      await service.moverCategoria(
        MoverCategoriaCommand(categoriaId: categoria.id, direccion: direccion),
      );
    } catch (_) {
      if (!context.mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No se pudo mover la categoría.')),
      );
    }
  }

  Future<void> _deleteCategory(
    BuildContext context,
    Categoria categoria,
  ) async {
    if (_deletingCategory) return;
    setState(() => _deletingCategory = true);

    showDialog<void>(
      context: context,
      barrierDismissible: false,
      builder: (_) =>
          DeleteCategoryDialog.checking(categoryName: categoria.nombre),
    );
    late LinkedCategoryProductsSummary linkedProducts;
    try {
      linkedProducts = LinkedCategoryProductsSummary(
        await widget.productoRepository.obtenerArticulosPorCategoria(
          categoria.id,
        ),
      );
    } catch (_) {
      if (!context.mounted) return;
      Navigator.of(context, rootNavigator: true).pop();
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No se pudo comprobar si la categoría tiene artículos vinculados.',
          ),
        ),
      );
      setState(() => _deletingCategory = false);
      return;
    }
    if (!mounted) return;
    Navigator.of(this.context, rootNavigator: true).pop();

    bool? confirmed;
    try {
      confirmed = linkedProducts.total == 0
          ? await _confirmEmptyCategoryDeletion(categoria)
          : await _resolveProductsAndDelete(categoria, linkedProducts);
    } catch (_) {
      confirmed = false;
    }
    if (!mounted) return;
    setState(() => _deletingCategory = false);
    if (confirmed == null) return;
    ScaffoldMessenger.of(this.context).showSnackBar(
      SnackBar(
        content: Text(
          confirmed
              ? 'Categoría eliminada.'
              : 'No se pudo eliminar la categoría. Inténtalo nuevamente.',
        ),
      ),
    );
  }

  Future<bool?> _confirmEmptyCategoryDeletion(Categoria categoria) {
    var deleting = false;
    return showDialog<bool>(
      context: context,
      barrierDismissible: false,
      builder: (dialogContext) => StatefulBuilder(
        builder: (_, setDialogState) => DeleteCategoryDialog.confirm(
          categoryName: categoria.nombre,
          deleting: deleting,
          onDelete: () async {
            if (deleting) return;
            setDialogState(() => deleting = true);
            final result = await _executeCategoryDeletion(
              categoria: categoria,
              productoIdsConfirmados: const [],
              resolucion: ResolucionProductosCategoria.none,
            );
            if (dialogContext.mounted) {
              Navigator.of(dialogContext).pop(result);
            }
          },
        ),
      ),
    );
  }

  Future<bool?> _resolveProductsAndDelete(
    Categoria categoria,
    LinkedCategoryProductsSummary linkedProducts,
  ) async {
    while (mounted) {
      final action = await showDialog<DeleteCategoryProductAction>(
        context: context,
        barrierDismissible: false,
        builder: (_) => DeleteCategoryOptionsDialog(
          categoryName: categoria.nombre,
          linkedCount: linkedProducts.total,
        ),
      );
      if (action == null || !mounted) return null;

      Categoria? destination;
      if (action == DeleteCategoryProductAction.move) {
        final categories = await widget.categoriaRepository.obtenerCategorias();
        if (!mounted) return null;
        final available = categories
            .where(
              (candidate) => candidate.id != categoria.id && candidate.activa,
            )
            .toList(growable: false);
        destination = await showDialog<Categoria>(
          context: context,
          barrierDismissible: false,
          builder: (_) =>
              CategoryDestinationPickerDialog(categories: available),
        );
        if (destination == null) continue;
      }
      if (!mounted) return null;

      var deleting = false;
      return showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (dialogContext) => StatefulBuilder(
          builder: (_, setDialogState) =>
              DeleteCategoryProductsConfirmationDialog(
                categoryName: categoria.nombre,
                linkedCount: linkedProducts.total,
                action: action,
                destinationName: destination?.nombre,
                deleting: deleting,
                onConfirm: () async {
                  if (deleting) return;
                  setDialogState(() => deleting = true);
                  final result = await _executeCategoryDeletion(
                    categoria: categoria,
                    productoIdsConfirmados: linkedProducts.productIds,
                    resolucion: action == DeleteCategoryProductAction.move
                        ? ResolucionProductosCategoria.move
                        : ResolucionProductosCategoria.uncategorize,
                    categoriaDestinoId: destination?.id,
                  );
                  if (dialogContext.mounted) {
                    Navigator.of(dialogContext).pop(result);
                  }
                },
              ),
        ),
      );
    }
    return null;
  }

  Future<bool> _executeCategoryDeletion({
    required Categoria categoria,
    required List<String> productoIdsConfirmados,
    required ResolucionProductosCategoria resolucion,
    String? categoriaDestinoId,
  }) async {
    try {
      final service =
          widget.categoriaCommandService ?? getIt<CategoriaCommandService>();
      await service.eliminarCategoria(
        EliminarCategoriaCommand(
          categoriaId: categoria.id,
          resolucion: resolucion,
          categoriaDestinoId: categoriaDestinoId,
          productoIdsConfirmados: productoIdsConfirmados,
        ),
      );
      return true;
    } catch (_) {
      return false;
    }
  }
}
