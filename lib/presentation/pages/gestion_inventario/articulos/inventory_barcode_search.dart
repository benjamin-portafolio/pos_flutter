import 'dart:collection';
import 'dart:ui' show ViewFocusEvent, ViewFocusState;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../../domain/articulos/codigo_barras.dart';

/// Captura como Caja: texto editable y una lectura completa por Enter. Las
/// letras conservan la búsqueda manual; no se infiere HID por velocidad.
class InventoryBarcodeSearch extends StatefulWidget {
  const InventoryBarcodeSearch({
    required this.controller,
    required this.focusNode,
    required this.onChanged,
    required this.onRead,
    required this.enabled,
    this.labelText,
    super.key,
  });

  final TextEditingController controller;
  final FocusNode focusNode;
  final ValueChanged<String> onChanged;
  final Future<void> Function(String) onRead;
  final bool enabled;
  final String? labelText;

  @override
  State<InventoryBarcodeSearch> createState() => _InventoryBarcodeSearchState();
}

class _InventoryBarcodeSearchState extends State<InventoryBarcodeSearch>
    with WidgetsBindingObserver {
  final _queue = Queue<String>();
  bool _processing = false;
  bool _scheduled = false;
  bool _routeVisible = false;
  bool _appActive = true;
  bool _windowFocused = true;

  bool get _available =>
      mounted &&
      widget.enabled &&
      _routeVisible &&
      _appActive &&
      _windowFocused;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    widget.focusNode.addListener(_focusChanged);
    _appActive =
        WidgetsBinding.instance.lifecycleState == null ||
        WidgetsBinding.instance.lifecycleState == AppLifecycleState.resumed;
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    _routeVisible = ModalRoute.isCurrentOf(context) ?? true;
    if (_routeVisible) _recover();
  }

  @override
  void didUpdateWidget(InventoryBarcodeSearch oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.focusNode != widget.focusNode) {
      oldWidget.focusNode.removeListener(_focusChanged);
      widget.focusNode.addListener(_focusChanged);
    }
    if (!oldWidget.enabled && widget.enabled) _recover();
  }

  void _focusChanged() {
    if (widget.focusNode.hasFocus) _scheduleRead();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appActive = state == AppLifecycleState.resumed;
    if (_appActive) _recover();
  }

  @override
  void didChangeViewFocus(ViewFocusEvent event) {
    if (event.viewId != View.of(context).viewId) return;
    _windowFocused = event.state == ViewFocusState.focused;
    if (_windowFocused) _recover();
  }

  void _recover() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!_available || _processing) return;
      // No retirar el teclado a otro campo o control que obtuvo foco
      // intencionalmente. La ruta y su FocusScope restauran los diálogos.
      final focused = FocusManager.instance.primaryFocus;
      if (focused != null &&
          focused is! FocusScopeNode &&
          !widget.focusNode.hasFocus) {
        return;
      }
      widget.focusNode.requestFocus();
      _scheduleRead();
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  void _submit(String _) {
    if (!_available || _processing || !widget.focusNode.hasFocus) return;
    final String? code;
    try {
      code = CodigoBarras.fromInput(widget.controller.text).value;
    } on ArgumentError {
      return; // Una consulta textual conserva su contenido y resultados.
    }
    if (code == null) return;
    // Copiar y retirar el texto antes de navegar: un Enter repetido o un
    // callback anterior no vuelve a admitir la misma lectura.
    widget.controller.clear();
    widget.onChanged('');
    _queue.addLast(code);
    _scheduleRead();
  }

  void _scheduleRead() {
    if (_scheduled || _processing || _queue.isEmpty || !_available) return;
    _scheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      _scheduled = false;
      if (!_available ||
          _processing ||
          _queue.isEmpty ||
          !widget.focusNode.hasFocus) {
        return;
      }
      setState(() => _processing = true);
      try {
        await widget.onRead(_queue.removeFirst());
      } finally {
        if (mounted) {
          setState(() => _processing = false);
          _recover();
        }
      }
    });
    WidgetsBinding.instance.ensureVisualUpdate();
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    widget.focusNode.removeListener(_focusChanged);
    _queue.clear();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Focus(
    onKeyEvent: (_, event) =>
        event is KeyRepeatEvent &&
            (event.logicalKey == LogicalKeyboardKey.enter ||
                event.logicalKey == LogicalKeyboardKey.numpadEnter)
        ? KeyEventResult.handled
        : KeyEventResult.ignored,
    child: TextField(
      key: const Key('article_search_field'),
      controller: widget.controller,
      focusNode: widget.focusNode,
      readOnly: !widget.enabled || _processing,
      textInputAction: TextInputAction.search,
      onEditingComplete: () {},
      onSubmitted: _submit,
      onTapOutside: (_) {},
      onTap: _scheduleRead,
      onChanged: widget.onChanged,
      decoration: InputDecoration(
        labelText: widget.labelText,
        hintText: 'Buscar artículos',
        border: InputBorder.none,
      ),
    ),
  );
}
