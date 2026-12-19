import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

import '../../../application/commands/ventas/cambiar_precio_linea_venta_borrador_command.dart';
import '../../../application/commands/ventas/cambio_precio_linea_intent.dart';
import '../../../application/commands/ventas/precio_linea_venta_borrador_command_service.dart';
import '../../../application/sync/payloads/precio_linea_venta_borrador_cambiado_payload.dart';
import '../../../application/sync/payloads/sale_item_snapshot.dart';
import '../../../domain/repositories/sale_draft_repository.dart';
import '../../../domain/ventas/measured_sale_calculator.dart';
import '../../../domain/ventas/sale_draft.dart';
import '../../../domain/ventas/sale_draft_item.dart';
import 'cash_money.dart';
import 'models/sale_draft_display.dart';
import 'models/sale_draft_snapshot.dart';

/// Edición sobre una base fija. Nunca escribe proyecciones ni recaptura catálogo.
class SaleLinePriceDialog extends StatefulWidget {
  const SaleLinePriceDialog({
    required this.sale,
    required this.item,
    required this.repository,
    required this.commands,
    super.key,
  });

  final SaleDraft sale;
  final SaleDraftItem item;
  final SaleDraftRepository repository;
  final PrecioLineaVentaBorradorCommandService commands;

  @override
  State<SaleLinePriceDialog> createState() => _SaleLinePriceDialogState();
}

class _SaleLinePriceDialogState extends State<SaleLinePriceDialog> {
  late final _before = SaleDraftSnapshot.fromItem(widget.item);
  late String _selection = widget.item.effectivePriceSource!;
  late final _amount = TextEditingController(
    text: SaleDraftDisplay.money(widget.item.unitPriceMinor).substring(1),
  );
  late final StreamSubscription<SaleDraft?> _subscription;
  CambioPrecioLineaIntent? _intent;
  bool _saving = false;
  bool _stale = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _subscription = widget.repository.watchCurrentDraft().listen(
      (sale) {
        if (mounted && !_sameBase(sale)) setState(() => _stale = true);
      },
      onError: (Object error) {
        if (mounted) setState(() => _stale = true);
      },
    );
  }

  bool _sameBase(SaleDraft? sale) =>
      sale?.id == widget.sale.id &&
      widget.repository.selectedDraftId == widget.sale.id &&
      sale?.version == widget.sale.version &&
      sale?.lastEventId == widget.sale.lastEventId &&
      sale?.totalMinor == widget.sale.totalMinor;

  int? get _price => switch (_selection) {
    'normal' => _before.normalPriceMinorSnapshot,
    'offer' => _before.offerPriceMinorSnapshot,
    _ => parseCashMoney(_amount.text),
  };

  int? get _previewTotal {
    final price = _price;
    if (price == null || price <= 0) return null;
    try {
      final total = const MeasuredSaleCalculator().totalMinor(
        unitPriceMinor: price,
        quantityAtomic: _before.quantity ?? _before.measuredQuantityAtomic!,
        priceReferenceQuantityAtomic: _before.priceReferenceQuantityAtomic ?? 1,
      );
      final saleTotal =
          BigInt.from(widget.sale.totalMinor) -
          BigInt.from(widget.item.totalMinor) +
          BigInt.from(total);
      if (saleTotal > BigInt.from(SaleItemSnapshot.maxInteger)) return null;
      return total;
    } on FormatException {
      return null;
    }
  }

  bool get _hasChange => !PrecioLineaVentaBorradorCambiadoPayload.isNoOp(
    before: _before,
    action: 'set_$_selection',
    unitPriceMinor: _selection == 'manual' ? _price : null,
  );

  Future<void> _apply() async {
    if (_saving || (_stale && _intent == null)) return;
    if (widget.repository.selectedDraftId != widget.sale.id) {
      setState(() {
        _stale = true;
        _error =
            'La venta cambió. Cierra y revisa la partida antes de continuar.';
      });
      return;
    }
    if (_intent == null && (_previewTotal == null || !_hasChange)) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      // Se prepara exclusivamente al aplicar. Un retry conserva TODO el intento.
      _intent ??= widget.commands.preparar(
        CambiarPrecioLineaVentaBorradorCommand(
          operationId: const Uuid().v4(),
          saleId: widget.sale.id,
          saleItemId: widget.item.id,
          expectedVersion: widget.sale.version,
          expectedDraftEventId: widget.sale.lastEventId!,
          expectedTotalMinor: widget.sale.totalMinor,
          expectedPriceSelection: widget.item.priceSelection!,
          action: 'set_$_selection',
          unitPriceMinor: _selection == 'manual' ? _price : null,
        ),
      );
      final result = await widget.commands.cambiarPrecioLinea(_intent!);
      final persisted = await widget.repository.watchCurrentDraft().first;
      if (!mounted) return;
      if (persisted?.id != widget.sale.id ||
          widget.repository.selectedDraftId != widget.sale.id ||
          persisted?.version != result.version ||
          persisted?.totalMinor != result.totalMinor ||
          persisted?.lastEventId !=
              (result.applied ? result.operationId : widget.sale.lastEventId)) {
        setState(() {
          _stale = true;
          _error =
              'La venta cambió. Cierra y revisa la partida antes de continuar.';
        });
        return;
      }
      Navigator.of(context).pop();
    } catch (error) {
      if (!mounted) return;
      setState(() {
        if (error is StateError && error.message.contains('stale_base')) {
          _stale = true;
          _error =
              'La venta cambió. Cierra y revisa la partida antes de continuar.';
        } else {
          final detail = error is StateError
              ? error.message
              : error is FormatException
              ? error.message
              : 'No se pudo guardar el cambio.';
          _error =
              '$detail Puedes reintentar la misma operación o cerrar y revisar.';
        }
      });
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  void dispose() {
    unawaited(_subscription.cancel());
    _amount.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final locked = _saving || _intent != null || _stale;
    final total = _previewTotal;
    final canRetry =
        widget.repository.selectedDraftId == widget.sale.id &&
        _intent != null &&
        _error != null &&
        !(_error?.startsWith('La venta cambió.') ?? false);
    void close() {
      if (!_saving) Navigator.of(context).pop();
    }

    return PopScope(
      canPop: !_saving,
      child: CallbackShortcuts(
        bindings: {const SingleActivator(LogicalKeyboardKey.escape): close},
        child: Focus(
          autofocus: true,
          child: AlertDialog(
            title: Row(
              children: [
                const Expanded(child: Text('Cambiar precio')),
                IconButton(
                  onPressed: _saving ? null : close,
                  tooltip: 'Cerrar',
                  icon: const Icon(Icons.close),
                ),
              ],
            ),
            scrollable: true,
            content: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    [
                      widget.item.productName,
                      if (widget.item.variantName != null)
                        widget.item.variantName!,
                    ].join(' · '),
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  Text(
                    'Cantidad conservada: ${SaleDraftDisplay.quantity(widget.item)}',
                  ),
                  Text(
                    widget.item.quantity == null
                        ? 'Precio por referencia: ${SaleDraftDisplay.price(widget.item)}'
                        : 'Precio por pieza',
                  ),
                  const SizedBox(height: 12),
                  RadioGroup<String>(
                    groupValue: _selection,
                    onChanged: (value) {
                      if (!locked && value != null) {
                        setState(() => _selection = value);
                      }
                    },
                    child: Column(
                      children: [
                        RadioListTile<String>(
                          key: const Key('line_price_normal'),
                          value: 'normal',
                          enabled: !locked,
                          title: const Text('Precio normal'),
                          subtitle: Text(
                            SaleDraftDisplay.money(
                              _before.normalPriceMinorSnapshot!,
                            ),
                          ),
                        ),
                        RadioListTile<String>(
                          key: const Key('line_price_offer'),
                          value: 'offer',
                          enabled:
                              !locked &&
                              _before.offerPriceMinorSnapshot != null,
                          title: const Text('Precio de oferta'),
                          subtitle: Text(
                            _before.offerPriceMinorSnapshot == null
                                ? 'Sin oferta configurada'
                                : SaleDraftDisplay.money(
                                    _before.offerPriceMinorSnapshot!,
                                  ),
                          ),
                        ),
                        RadioListTile<String>(
                          key: const Key('line_price_manual'),
                          value: 'manual',
                          enabled: !locked,
                          title: const Text('Otro precio'),
                          subtitle: const Text('Elegido por el vendedor'),
                        ),
                      ],
                    ),
                  ),
                  if (_selection == 'manual')
                    TextField(
                      key: const Key('line_price_amount'),
                      controller: _amount,
                      readOnly: locked,
                      keyboardType: const TextInputType.numberWithOptions(
                        decimal: true,
                      ),
                      decoration: InputDecoration(
                        labelText: widget.item.quantity == null
                            ? 'Precio por referencia'
                            : 'Precio por pieza',
                        prefixText: '\$ ',
                        errorText: total == null
                            ? 'Ingresa un precio positivo con hasta dos decimales y dentro del rango.'
                            : null,
                      ),
                      onChanged: (_) => setState(() {}),
                      onSubmitted: (_) => _apply(),
                    ),
                  const SizedBox(height: 12),
                  Text(
                    'Importe antes: ${SaleDraftDisplay.money(widget.item.totalMinor)}',
                  ),
                  Text(
                    'Importe después: ${total == null ? '—' : SaleDraftDisplay.money(total)}',
                    key: const Key('line_price_preview'),
                  ),
                  if (_stale)
                    const Text(
                      'La base cambió. Cierra y revisa la venta. Si hubo un error al guardar, '
                      'Reintentar recupera únicamente la operación original.',
                      key: Key('line_price_stale'),
                    ),
                  if (_error != null)
                    Text(
                      _error!,
                      key: const Key('line_price_error'),
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: _saving ? null : close,
                child: const Text('Cancelar'),
              ),
              FilledButton(
                key: const Key('apply_line_price'),
                onPressed:
                    !_saving &&
                        (canRetry ||
                            (!_stale &&
                                _intent == null &&
                                total != null &&
                                _hasChange))
                    ? _apply
                    : null,
                child: Text(
                  _saving
                      ? 'Guardando…'
                      : canRetry
                      ? 'Reintentar'
                      : 'Aplicar',
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
