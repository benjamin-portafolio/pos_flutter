import '../gestion_clientes/customer_cards/customer_loyalty_panel.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import 'package:uuid/uuid.dart';

import '../../../application/commands/ventas/actualizar_producto_borrador_command.dart';
import '../../../application/commands/ventas/eliminar_producto_borrador_command.dart';

import '../../../application/commands/articulos/producto_command_service.dart';
import '../../../application/commands/cotizaciones/cotizacion_command_service.dart';
import '../../../application/commands/cotizaciones/guardar_cotizacion_command.dart';
import '../../../application/commands/cotizaciones/quotation_already_linked_exception.dart';
import '../../../application/commands/customer_cards/customer_loyalty_command_service.dart';
import '../../../application/commands/customer_cards/select_sale_customer_command.dart';
import '../../../application/commands/ventas/cambiar_tarifa_venta_borrador_command.dart';
import '../../../application/commands/ventas/limpiar_venta_borrador_command.dart';
import '../../../application/commands/ventas/venta_borrador_command_service.dart';
import '../../../core/di/injection.dart';
import '../../../domain/repositories/producto_repository.dart';
import '../../../domain/repositories/quotation_repository.dart';
import '../../../domain/repositories/sale_draft_repository.dart';
import '../../../domain/repositories/unidad_inventario_repository.dart';
import '../../../domain/ventas/sale_draft.dart';
import '../../../domain/ventas/sale_draft_item.dart';
import '../../widgets/article_search_bar.dart';
import '../articulos/article_search_screen.dart';
import '../cotizaciones/quotation_ticket_screen.dart';
import 'barcode/barcode_read_gate.dart';
import 'barcode/physical_barcode_reader.dart';
import 'barcode/sale_barcode_read_coordinator.dart';
import 'draft_item_inline_editor.dart';
import 'models/sale_draft_display.dart';
import 'payment_method_screen.dart';
import 'sale_barcode_scanner_screen.dart';
import 'sale_draft_tabs_bar.dart';
import 'sale_pricing_review_dialog.dart';
import 'sale_line_price_dialog.dart';
import '../../../application/commands/ventas/precio_linea_venta_borrador_command_service.dart';
import 'sale_draft_tabs_controller.dart';

class CajaScreen extends StatefulWidget {
  const CajaScreen({
    this.saleDraftRepository,
    this.quotationRepository,
    this.cotizacionCommandService,
    this.ventaBorradorCommandService,
    this.precioLineaCommandService,
    this.productoRepository,
    this.productoCommandService,
    this.unidadInventarioRepository,
    this.onOpenCaja,
    super.key,
  });

  final SaleDraftRepository? saleDraftRepository;
  final QuotationRepository? quotationRepository;
  final CotizacionCommandService? cotizacionCommandService;
  final VentaBorradorCommandService? ventaBorradorCommandService;
  final PrecioLineaVentaBorradorCommandService? precioLineaCommandService;
  final ProductoRepository? productoRepository;
  final ProductoCommandService? productoCommandService;
  final UnidadInventarioRepository? unidadInventarioRepository;
  final VoidCallback? onOpenCaja;

  @override
  CajaScreenState createState() => CajaScreenState();
}

class CajaScreenState extends State<CajaScreen> {
  late final _repository =
      widget.saleDraftRepository ?? getIt<SaleDraftRepository>();
  late var _draft = _repository.watchCurrentDraft();
  late final _tabStorage = PageStorage.maybeOf(context);
  late final _tabs = SaleDraftTabsController(
    _repository,
    snapshot:
        _tabStorage?.readState(context, identifier: _repository)
            as SaleDraftTabsSnapshot?,
  )..addListener(_rememberTabs);

  void _rememberTabs() {
    _tabStorage?.writeState(context, _tabs.snapshot, identifier: _repository);
  }

  final _physicalReader = GlobalKey<PhysicalBarcodeReaderState>();
  bool _resolvingReads = false;
  bool get isReaderEnabled =>
      _physicalReader.currentState?.isEnabled == true ||
      _restoreReaderAfterEdit;
  void restoreReader() {
    if (mounted && !_busy && _editingItemId == null) {
      _physicalReader.currentState?.enableReader();
    }
  }

  bool get _physicalReaderAvailable =>
      defaultTargetPlatform == TargetPlatform.macOS ||
      defaultTargetPlatform == TargetPlatform.windows ||
      defaultTargetPlatform == TargetPlatform.android;

  /// Home/menu deben esperar esta barrera antes de salir o abrir otra ruta.
  Future<bool> prepareToLeave() async {
    if (_busy) return false;
    setState(() {
      _resolvingReads = true;
      _editingItemId = null;
      _restoreReaderAfterEdit = false;
    });
    try {
      await _physicalReader.currentState?.finish();
      return mounted;
    } finally {
      if (mounted) setState(() => _resolvingReads = false);
    }
  }

  Future<void> _runAction(
    Future<void> Function() action, {
    bool keepIdleReader = false,
  }) async {
    if (_busy) return;
    final reader = _physicalReader.currentState;
    final restoreMode = reader?.isEnabled == true || _restoreReaderAfterEdit;
    final retainedReader =
        keepIdleReader &&
        _editingItemId == null &&
        reader?.pauseIfIdle() == true;
    setState(() {
      _resolvingReads = true;
      _editingItemId = null;
      _restoreReaderAfterEdit = false;
    });
    try {
      if (!retainedReader) await reader?.finish();
      if (mounted) await action();
    } finally {
      if (mounted) {
        if (_editingItemId != null && restoreMode) {
          _restoreReaderAfterEdit = true;
        }
        setState(() => _resolvingReads = false);
        // La selección puede haber cambiado; reconstruir antes de reabrir el HID.
        if (!retainedReader) await WidgetsBinding.instance.endOfFrame;
        if (mounted && restoreMode && _editingItemId == null) {
          reader?.enableReader();
        }
      }
    }
  }

  Future<void> _openSearch([String initialQuery = '']) => _runAction(
    () => Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => ArticleSearchScreen(
          productoRepository:
              widget.productoRepository ?? getIt<ProductoRepository>(),
          saleDraftRepository: _repository,
          ventaBorradorCommandService: widget.ventaBorradorCommandService,
          initialQuery: initialQuery,
          cajaBarcodeSearch: true,
          productoCommandService: widget.productoCommandService,
        ),
      ),
    ),
  );

  bool _clearing = false;
  bool _quoting = false;
  GuardarCotizacionCommand? _quotationIntent;
  String? _editingItemId;
  String? _selectedItemId;
  bool _editorSaving = false;
  bool _restoreReaderAfterEdit = false;
  bool get _busy => _resolvingReads || _editorSaving;

  CambiarTarifaVentaBorradorCommand? _pricingIntent;

  Future<void> _togglePricing() => _runAction(() async {
    try {
      final sale = await _repository.watchCurrentDraft().first;
      if (!mounted) return;
      final saleId = sale?.id ?? _repository.selectedDraftId;
      if (saleId == null) return;
      final mode = sale?.pricingMode == 'offer' ? 'normal' : 'offer';
      final previous = _pricingIntent;
      final command =
          previous != null &&
              previous.saleId == saleId &&
              previous.pricingMode == mode &&
              previous.expectedVersion == (sale?.version ?? 0) &&
              previous.expectedDraftEventId == sale?.lastEventId &&
              previous.expectedTotalMinor == (sale?.totalMinor ?? 0)
          ? previous
          : CambiarTarifaVentaBorradorCommand(
              operationId: const Uuid().v4(),
              saleId: saleId,
              pricingMode: mode,
              expectedVersion: sale?.version ?? 0,
              expectedDraftEventId: sale?.lastEventId,
              expectedTotalMinor: sale?.totalMinor ?? 0,
            );
      _pricingIntent = command;
      final commands =
          widget.ventaBorradorCommandService ??
          getIt<VentaBorradorCommandService>();
      if (sale != null && sale.items.isNotEmpty) {
        final preview = await commands.previewTarifa(command);
        if (!mounted) return;
        final accepted = await showDialog<bool>(
          context: context,
          builder: (_) => SalePricingReviewDialog(preview: preview),
        );
        if (accepted != true || !mounted) {
          _pricingIntent = null;
          return;
        }
      }
      await commands.cambiarTarifa(command);
      _pricingIntent = null;
    } catch (error) {
      if (mounted) {
        final message = error is StateError
            ? error.message
            : error is FormatException
            ? error.message
            : 'No se pudo guardar el cambio.';
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'No se pudo confirmar el cambio de tarifa. $message '
              'Revisa la venta actual antes de volver a intentar.',
            ),
            duration: const Duration(seconds: 8),
          ),
        );
      }
    } finally {
      // Líneas, tarifa y total siempre vuelven a la misma lectura persistida.
      if (mounted) setState(() => _draft = _repository.watchCurrentDraft());
    }
  });

  Future<void> _closeEditor() async {
    if (mounted) await _runAction(() async {});
  }

  void _setEditorSaving(bool saving) {
    if (mounted) setState(() => _editorSaving = saving);
  }

  Future<void> _quote() => _runAction(() async {
    final sale = await _repository.watchCurrentDraft().first;
    if (!mounted ||
        sale == null ||
        sale.items.isEmpty ||
        sale.lastEventId == null) {
      return;
    }
    setState(() => _quoting = true);
    try {
      if (_quotationIntent?.saleId != sale.id ||
          _quotationIntent?.expectedDraftEventId != sale.lastEventId) {
        _quotationIntent = GuardarCotizacionCommand(
          saleId: sale.id,
          expectedDraftEventId: sale.lastEventId!,
        );
      }
      String quotationId;
      LimpiarVentaBorradorCommand? emissionDraft;
      try {
        final result =
            await (widget.cotizacionCommandService ??
                    getIt<CotizacionCommandService>())
                .guardar(_quotationIntent!);
        quotationId = result.quotationId;
        emissionDraft = LimpiarVentaBorradorCommand(
          saleId: sale.id,
          expectedDraftEventId: sale.lastEventId,
        );
      } on QuotationAlreadyLinkedException catch (linked) {
        quotationId = linked.quotationId;
      }
      if (!mounted || ModalRoute.of(context)?.isCurrent != true) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => QuotationTicketScreen(
            quotationId: quotationId,
            repository: widget.quotationRepository,
            emissionDraft: emissionDraft,
            draftCommands: widget.ventaBorradorCommandService,
          ),
        ),
      );
      // Una consulta posterior se abre como historial, sin limpiar la captura.
      _quotationIntent = null;
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No se pudo guardar la cotización. Revisa la captura e intenta nuevamente.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _quoting = false);
    }
  });

  Future<void> _openPayment({bool enteredWithEnter = false}) =>
      _runAction(() async {
        final sale = await _repository.watchCurrentDraft().first;
        if (!mounted || sale == null || sale.items.isEmpty) return;
        await Navigator.of(context).push<void>(
          MaterialPageRoute(
            builder: (_) => PaymentMethodScreen(
              saleDraftRepository: _repository,
              totalMinor: sale.totalMinor,
              initialClienteId: sale.clienteId,
              draft: sale,
              saleId: sale.id,
              expectedDraftEventId: sale.lastEventId,
              expectedVersion: sale.version,
              consumeOpeningEnter: enteredWithEnter,
            ),
          ),
        );
      });

  final _barcodeClock = Stopwatch()..start();
  late final _barcodeGate = BarcodeReadGate(clock: () => _barcodeClock.elapsed);

  Future<void> _openBarcodeScanner() => _runAction(() async {
    await Navigator.of(context).push<void>(
      MaterialPageRoute(
        builder: (_) => SaleBarcodeScannerScreen(
          productoRepository: widget.productoRepository,
          saleDraftRepository: _repository,
          ventaBorradorCommandService: widget.ventaBorradorCommandService,
          productoCommandService: widget.productoCommandService,
          readGate: _barcodeGate,
        ),
      ),
    );
  });

  @override
  void dispose() {
    _tabs.removeListener(_rememberTabs);
    _tabs.dispose();
    _barcodeClock.stop();
    super.dispose();
  }

  Future<void> _clear() => _runAction(() async {
    final sale = await _repository.watchCurrentDraft().first;
    if (!mounted || sale == null) return;
    setState(() => _clearing = true);
    try {
      await (widget.ventaBorradorCommandService ??
              getIt<VentaBorradorCommandService>())
          .limpiar(
            LimpiarVentaBorradorCommand(
              saleId: sale.id,
              expectedDraftEventId: sale.lastEventId,
            ),
          );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('No se pudo limpiar la venta. Intenta nuevamente.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _clearing = false);
    }
  });

  Future<void> _removeCustomer(SaleDraft sale) => _runAction(() async {
    try {
      await getIt<CustomerLoyaltyCommandService>().select(
        SelectSaleCustomerCommand(
          saleId: sale.id,
          expectedEventId: sale.lastEventId,
          clienteId: null,
        ),
      );
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Cliente quitado de esta venta.')),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No se pudo quitar el cliente. Revisa la venta e intenta nuevamente.',
            ),
          ),
        );
      }
    }
  });

  Future<void> _openEditor(String itemId) => _runAction(() async {
    final sale = await _repository.watchCurrentDraft().first;
    if (!mounted || sale == null) return;
    final items = sale.items.where((item) => item.id == itemId);
    if (items.isEmpty) return;
    setState(() {
      _editingItemId = items.single.id;
      _selectedItemId = items.single.id;
    });
  });

  Future<void> _openPrice(String saleId, String itemId) async {
    if (_busy) return;
    // Nunca descartar texto de cantidad pendiente al abrir un segundo editor.
    if (_editingItemId != null) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'Termina la cantidad con Listo o Cancelar edición antes de cambiar el precio.',
          ),
        ),
      );
      return;
    }
    final returnFocus = FocusManager.instance.primaryFocus;
    final restoreReader = isReaderEnabled;
    await _runAction(() async {
      try {
        // La barrera drena lecturas antes de fijar la base de precio.
        final sale = await _repository.watchCurrentDraft().first;
        if (!mounted ||
            sale?.id != saleId ||
            _repository.selectedDraftId != saleId) {
          return;
        }
        final item = sale!.items.where((i) => i.id == itemId).firstOrNull;
        if (item == null) return;
        if (item.priceSnapshotVersion == null) {
          throw StateError(
            'Recaptura explícita: la partida legada no acredita alternativas.',
          );
        }
        final commands =
            widget.precioLineaCommandService ??
            getIt<PrecioLineaVentaBorradorCommandService>();
        await commands.availability.requireCompatible();
        if (!mounted) return;
        setState(() => _selectedItemId = itemId);
        await showDialog<void>(
          context: context,
          barrierDismissible: false,
          builder: (_) => SaleLinePriceDialog(
            sale: sale,
            item: item,
            repository: _repository,
            commands: commands,
          ),
        );
      } catch (error) {
        if (mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              content: Text(
                error is StateError
                    ? error.message
                    : 'No se pudo abrir el precio. Revisa la venta.',
              ),
            ),
          );
        }
      }
    });
    if (mounted &&
        !restoreReader &&
        returnFocus?.context != null &&
        returnFocus!.canRequestFocus) {
      returnFocus.requestFocus();
    }
  }

  Future<void> _editLastItem() async {
    if (_busy ||
        _editingItemId != null ||
        !(ModalRoute.isCurrentOf(context) ?? true)) {
      return;
    }
    await _runAction(() async {
      final sale = await _repository.watchCurrentDraft().first;
      if (mounted && sale != null && sale.items.isNotEmpty) {
        setState(() {
          _editingItemId = sale.items.last.id;
          _selectedItemId = sale.items.last.id;
        });
      }
    });
  }

  Future<void> _quickAction(String id, {int? delta}) => _runAction(() async {
    final sale = await _repository.watchCurrentDraft().first;
    if (!mounted || sale == null) return;
    final matches = sale.items.where((item) => item.id == id);
    if (matches.isEmpty) return;
    final item = matches.single;
    setState(() => _selectedItemId = id);
    final commands =
        widget.ventaBorradorCommandService ??
        getIt<VentaBorradorCommandService>();
    try {
      if (delta != null && item.quantity == null) return;
      final quantity = delta == null ? 0 : item.quantity! + delta;
      if (quantity <= 0) {
        await commands.eliminarProducto(
          EliminarProductoBorradorCommand(saleItemId: id),
        );
        if (mounted) setState(() => _selectedItemId = null);
      } else {
        await commands.actualizarProducto(
          ActualizarProductoBorradorCommand(saleItemId: id, quantity: quantity),
        );
      }
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No se pudo confirmar el cambio. Revisa la venta antes de volver a intentar.',
            ),
          ),
        );
      }
    }
  }, keepIdleReader: true);

  Widget _buildSaleBody(SaleDraft? sale, String total) => ColoredBox(
    color: const Color(0xFFE6E6E6),
    child: LayoutBuilder(
      builder: (context, constraints) {
        final desktop = switch (defaultTargetPlatform) {
          TargetPlatform.macOS ||
          TargetPlatform.windows ||
          TargetPlatform.linux => true,
          _ => false,
        };
        final sidebar = desktop && constraints.maxWidth >= 900;
        final compact = constraints.maxHeight < 250;
        final summary = _SaleTotal(
          total: total,
          summary: SaleDraftDisplay.summary(sale),
          sidebar: sidebar,
          compact: compact,
          hasCustomer: sale?.clienteId != null,
          onRemoveCustomer: _busy || sale?.clienteId == null
              ? null
              : () => _removeCustomer(sale!),
        );
        final actions = _buildSaleActions(sale, total, sidebar: sidebar);
        return Flex(
          direction: sidebar ? Axis.horizontal : Axis.vertical,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: _buildSaleList(sale, showCustomer: !sidebar)),
            if (sidebar)
              SizedBox(
                width: 300,
                child: Card(
                  margin: const EdgeInsets.fromLTRB(0, 12, 12, 12),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      summary,
                      Expanded(
                        child: LayoutBuilder(
                          builder: (context, constraints) =>
                              SingleChildScrollView(
                                child: ConstrainedBox(
                                  constraints: BoxConstraints(
                                    minHeight: constraints.maxHeight,
                                  ),
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.stretch,
                                    mainAxisAlignment:
                                        MainAxisAlignment.spaceBetween,
                                    children: [
                                      if (sale?.clienteId != null)
                                        Padding(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                          ),
                                          child: CustomerLoyaltyPanel(
                                            clienteId: sale!.clienteId!,
                                            draft: sale,
                                          ),
                                        )
                                      else
                                        const SizedBox.shrink(),
                                      actions,
                                    ],
                                  ),
                                ),
                              ),
                        ),
                      ),
                    ],
                  ),
                ),
              )
            else
              ConstrainedBox(
                constraints: BoxConstraints(
                  maxHeight: constraints.maxHeight * (compact ? 0.7 : 0.55),
                ),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.stretch,
                  children: [
                    summary,
                    Flexible(child: SingleChildScrollView(child: actions)),
                  ],
                ),
              ),
          ],
        );
      },
    ),
  );

  Widget _buildSaleList(
    SaleDraft? sale, {
    required bool showCustomer,
  }) => ListView(
    key: const Key('sale_product_list'),
    padding: const EdgeInsets.all(12),
    children: [
      if (showCustomer && sale?.clienteId != null)
        CustomerLoyaltyPanel(clienteId: sale!.clienteId!, draft: sale),
      if (sale == null || sale.items.isEmpty)
        const Padding(
          padding: EdgeInsets.symmetric(vertical: 32),
          child: Text('La venta está vacía.', textAlign: TextAlign.center),
        )
      else
        Card(
          margin: EdgeInsets.zero,
          child: Column(
            children: [
              for (var i = sale.items.length - 1; i >= 0; i--) ...[
                if (i < sale.items.length - 1) const Divider(height: 1),
                _SaleLine(
                  key: ValueKey(sale.items[i].id),
                  item: sale.items[i],
                  highlighted: _selectedItemId == sale.items[i].id,
                  onSelect: () =>
                      setState(() => _selectedItemId = sale.items[i].id),
                  onIncrement: _busy
                      ? null
                      : () => _quickAction(sale.items[i].id, delta: 1),
                  onDecrement: _busy
                      ? null
                      : () => _quickAction(sale.items[i].id, delta: -1),
                  onDelete: _busy ? null : () => _quickAction(sale.items[i].id),
                  onPrice: _busy
                      ? null
                      : () => _openPrice(sale.id, sale.items[i].id),
                  offerMode: sale.pricingMode == 'offer',
                  selected: _editingItemId == sale.items[i].id,
                  editor: _editingItemId == sale.items[i].id
                      ? DraftItemInlineEditor(
                          item: sale.items[i],
                          enabled: !_busy,
                          ventaBorradorCommandService:
                              widget.ventaBorradorCommandService,
                          unidadInventarioRepository:
                              widget.unidadInventarioRepository,
                          onClose: _closeEditor,
                          onSavingChanged: _setEditorSaving,
                        )
                      : null,
                  onEdit: _busy ? null : () => _openEditor(sale.items[i].id),
                  onClose: _busy ? null : _closeEditor,
                ),
              ],
            ],
          ),
        ),
    ],
  );

  Widget _buildSaleActions(
    SaleDraft? sale,
    String total, {
    required bool sidebar,
  }) {
    Widget action(Widget child, int flex) => sidebar
        ? SizedBox(width: double.infinity, child: child)
        : Expanded(flex: flex, child: child);
    return Padding(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
      child: Flex(
        direction: sidebar ? Axis.vertical : Axis.horizontal,
        mainAxisSize: MainAxisSize.min,
        spacing: 8,
        children: [
          action(
            Semantics(
              key: const Key('sale_pricing_state'),
              toggled: sale?.pricingMode == 'offer',
              child: OutlinedButton.icon(
                key: const Key('sale_offer_toggle'),
                onPressed: _busy ? null : _togglePricing,
                style: OutlinedButton.styleFrom(
                  backgroundColor: sale?.pricingMode == 'offer'
                      ? Theme.of(context).colorScheme.primaryContainer
                      : null,
                  padding: const EdgeInsets.symmetric(horizontal: 4),
                ),
                icon: Icon(
                  sale?.pricingMode == 'offer'
                      ? Icons.local_offer
                      : Icons.local_offer_outlined,
                  size: 16,
                ),
                label: const FittedBox(
                  fit: BoxFit.scaleDown,
                  child: Text('Oferta'),
                ),
              ),
            ),
            3,
          ),
          action(
            FilledButton.icon(
              onPressed: sale == null || _busy ? null : _clear,
              style: FilledButton.styleFrom(
                backgroundColor: Theme.of(context).colorScheme.error,
                padding: const EdgeInsets.symmetric(horizontal: 6),
              ),
              icon: const Icon(Icons.delete_sweep_outlined, size: 18),
              label: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(_clearing ? 'Limpiando…' : 'Limpiar venta'),
              ),
            ),
            4,
          ),
          action(
            OutlinedButton.icon(
              onPressed:
                  sale == null ||
                      sale.items.isEmpty ||
                      sale.lastEventId == null ||
                      _busy
                  ? null
                  : _quote,
              style: OutlinedButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 6),
              ),
              icon: const Icon(Icons.request_quote_outlined, size: 18),
              label: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text(_quoting ? 'Guardando…' : 'Cotizar'),
              ),
            ),
            3,
          ),
          action(
            FilledButton(
              onPressed: sale == null || sale.items.isEmpty || _busy
                  ? null
                  : () => _openPayment(),
              style: FilledButton.styleFrom(
                padding: const EdgeInsets.symmetric(horizontal: 6),
              ),
              child: FittedBox(
                fit: BoxFit.scaleDown,
                child: Text('Cobrar: $total'),
              ),
            ),
            4,
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) => CallbackShortcuts(
    bindings: {
      const SingleActivator(LogicalKeyboardKey.f2): _editLastItem,
      if (_editingItemId == null)
        const SingleActivator(LogicalKeyboardKey.delete): () {
          if (!_busy &&
              _selectedItemId != null &&
              (ModalRoute.isCurrentOf(context) ?? true)) {
            _quickAction(_selectedItemId!);
          }
        },
    },
    child: SafeArea(
      child: Column(
        children: [
          SaleDraftTabsBar(
            controller: _tabs,
            enabled: !_busy,
            onSelect: (index) {
              if (index == _tabs.selectedIndex) return;
              _runAction(() async => _tabs.select(index));
            },
            onAdd: () => _runAction(() async => _tabs.add()),
          ),
          if (!_physicalReaderAvailable)
            AbsorbPointer(
              absorbing: _busy,
              child: ArticleSearchBar(
                showQuickAdd: false,
                productoRepository: widget.productoRepository,
                saleDraftRepository: _repository,
                ventaBorradorCommandService: widget.ventaBorradorCommandService,
                onOpenCaja: widget.onOpenCaja,
                onOpenSearch: _openSearch,
                onScanBarcode: _busy ? null : _openBarcodeScanner,
              ),
            ),
          if (_physicalReaderAvailable)
            PhysicalBarcodeReader(
              key: _physicalReader,
              productoRepository:
                  widget.productoRepository ?? getIt<ProductoRepository>(),
              createArticle: (command) =>
                  (widget.productoCommandService ??
                          getIt<ProductoCommandService>())
                      .crearArticulo(command),
              assignBarcode: (command) =>
                  (widget.productoCommandService ??
                          getIt<ProductoCommandService>())
                      .asignarCodigoBarrasVariante(command),
              saleDraftRepository:
                  widget.saleDraftRepository ?? getIt<SaleDraftRepository>(),
              onOpenSearch: _openSearch,
              onScanBarcode: _openBarcodeScanner,
              onCharge: _busy
                  ? null
                  : () => _openPayment(enteredWithEnter: true),
              interactionEnabled: !_busy && _editingItemId == null,
              coordinator: SaleBarcodeReadCoordinator(
                products:
                    widget.productoRepository ?? getIt<ProductoRepository>(),
                commands:
                    widget.ventaBorradorCommandService ??
                    getIt<VentaBorradorCommandService>(),
              ),
            ),
          Expanded(
            child: StreamBuilder<SaleDraft?>(
              stream: _draft,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Center(
                    child: Text('No se pudo cargar la venta.'),
                  );
                }
                if (snapshot.connectionState == ConnectionState.waiting) {
                  return const Center(child: CircularProgressIndicator());
                }
                final sale = snapshot.data;
                final total = SaleDraftDisplay.money(sale?.totalMinor ?? 0);
                return _buildSaleBody(sale, total);
              },
            ),
          ),
        ],
      ),
    ),
  );
}

class _SaleLine extends StatelessWidget {
  const _SaleLine({
    required this.item,
    required this.highlighted,
    required this.onSelect,
    required this.onIncrement,
    required this.onDecrement,
    required this.onDelete,
    required this.offerMode,
    required this.onPrice,
    required this.onEdit,
    required this.onClose,
    required this.selected,
    required this.editor,
    super.key,
  });
  final SaleDraftItem item;
  final bool highlighted;
  final VoidCallback onSelect;
  final VoidCallback? onIncrement;
  final VoidCallback? onDecrement;
  final VoidCallback? onDelete;
  final bool offerMode;
  final VoidCallback? onPrice;
  final VoidCallback? onEdit;
  final VoidCallback? onClose;
  final bool selected;
  final Widget? editor;

  @override
  Widget build(BuildContext context) => ColoredBox(
    color: highlighted
        ? Theme.of(context).colorScheme.primaryContainer.withValues(alpha: 0.35)
        : Colors.transparent,
    child: Padding(
      padding: const EdgeInsets.all(8),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Expanded(
                flex: 2,
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    GestureDetector(
                      onTap: onSelect,
                      child: Text(
                        [
                          item.productName,
                          if (item.variantName != null) item.variantName!,
                        ].join(' · '),
                        style: const TextStyle(fontWeight: FontWeight.w600),
                      ),
                    ),
                    Text(
                      item.effectivePriceOrigin == 'manual'
                          ? 'Precio del vendedor'
                          : item.effectivePriceOrigin == 'offer'
                          ? 'Oferta aplicada'
                          : item.effectivePriceOrigin == 'unknown'
                          ? 'Precio capturado · tarifa sin acreditar'
                          : offerMode &&
                                item.priceSelection == 'inherit' &&
                                item.offerPriceMinorSnapshot == null
                          ? 'Precio normal · sin oferta capturada'
                          : 'Precio normal',
                      style: Theme.of(context).textTheme.bodySmall,
                    ),
                    const SizedBox(height: 4),
                    Wrap(
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        Text('${SaleDraftDisplay.quantity(item)} × '),
                        TextButton(
                          key: Key('sale_line_price_${item.id}'),
                          onPressed: onPrice,
                          style: TextButton.styleFrom(
                            padding: const EdgeInsets.symmetric(horizontal: 4),
                            minimumSize: const Size(48, 40),
                          ),
                          child: Semantics(
                            label: 'Cambiar precio de ${item.productName}',
                            child: Text(SaleDraftDisplay.price(item)),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  SaleDraftDisplay.money(item.totalMinor),
                  textAlign: TextAlign.end,
                  style: const TextStyle(fontWeight: FontWeight.w600),
                ),
              ),
              IconButton(
                onPressed: selected ? onClose : onEdit,
                tooltip: selected ? 'Cerrar edición' : 'Editar artículo',
                icon: Icon(selected ? Icons.close : Icons.edit, size: 18),
              ),
            ],
          ),
          if (!selected)
            Wrap(
              alignment: WrapAlignment.end,
              children: [
                if (item.quantity != null) ...[
                  IconButton(
                    onPressed: onDecrement,
                    tooltip: 'Disminuir cantidad',
                    icon: const Icon(Icons.remove),
                  ),
                  IconButton(
                    onPressed: onIncrement,
                    tooltip: 'Aumentar cantidad',
                    icon: const Icon(Icons.add),
                  ),
                ],
                IconButton(
                  onPressed: onDelete,
                  tooltip: 'Eliminar artículo',
                  icon: const Icon(Icons.delete_outline),
                ),
              ],
            ),
          ?editor,
        ],
      ),
    ),
  );
}

class _SaleTotal extends StatelessWidget {
  const _SaleTotal({
    required this.total,
    required this.summary,
    required this.sidebar,
    required this.compact,
    required this.hasCustomer,
    required this.onRemoveCustomer,
  });

  final String total;
  final String summary;
  final bool sidebar;
  final bool compact;
  final bool hasCustomer;
  final VoidCallback? onRemoveCustomer;

  @override
  Widget build(BuildContext context) {
    final amount = FittedBox(
      fit: BoxFit.scaleDown,
      alignment: Alignment.centerRight,
      child: Text(
        total,
        key: const Key('sale_total_amount'),
        style: TextStyle(
          fontSize: sidebar ? 48 : 40,
          fontWeight: FontWeight.bold,
        ),
      ),
    );
    return ColoredBox(
      color: Theme.of(context).colorScheme.surface,
      child: Padding(
        padding: compact
            ? const EdgeInsets.symmetric(horizontal: 16, vertical: 4)
            : const EdgeInsets.fromLTRB(16, 12, 16, 8),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (!compact || hasCustomer) ...[
              ConstrainedBox(
                constraints: BoxConstraints(minHeight: sidebar ? 32 : 48),
                child: Row(
                  children: [
                    Flexible(
                      child: Text(
                        'TOTAL DE LA VENTA',
                        style: Theme.of(context).textTheme.labelLarge,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (hasCustomer)
                      IconButton(
                        key: const Key('sale_remove_customer'),
                        onPressed: onRemoveCustomer,
                        tooltip: 'Quitar cliente de esta venta',
                        constraints: BoxConstraints.tightFor(
                          width: sidebar ? 32 : 48,
                          height: sidebar ? 32 : 48,
                        ),
                        padding: EdgeInsets.zero,
                        style: IconButton.styleFrom(
                          tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                        ),
                        icon: const Icon(Icons.close, size: 18),
                      ),
                  ],
                ),
              ),
              const SizedBox(height: 4),
            ],
            Semantics(
              label: compact && !hasCustomer ? 'TOTAL DE LA VENTA' : null,
              child: amount,
            ),
            if (!compact) ...[
              const SizedBox(height: 8),
              Tooltip(
                message: summary,
                child: Text(
                  summary,
                  style: Theme.of(context).textTheme.bodySmall,
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }
}
