import 'package:flutter/material.dart';
import '../../../../application/barcode_printing/barcode_print_output.dart';
import '../../../../application/customer_cards/customer_card_reprint_service.dart';
import '../../../../core/di/injection.dart';
import '../../../../domain/customer_cards/assigned_customer_card.dart';
import '../../../../domain/repositories/customer_card_repository.dart';
import 'customer_card_preview_screen.dart';

class CustomerAssignedCardsPanel extends StatefulWidget {
  const CustomerAssignedCardsPanel({required this.clienteId, super.key});

  final String clienteId;

  @override
  State<CustomerAssignedCardsPanel> createState() =>
      _CustomerAssignedCardsPanelState();
}

class _CustomerAssignedCardsPanelState
    extends State<CustomerAssignedCardsPanel> {
  Stream<List<AssignedCustomerCard>>? _cards;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    _observe();
  }

  void _observe() {
    if (getIt.isRegistered<CustomerCardRepository>()) {
      _cards = getIt<CustomerCardRepository>().watchAssignedCards(
        widget.clienteId,
      );
    }
  }

  @override
  void didUpdateWidget(covariant CustomerAssignedCardsPanel oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.clienteId != widget.clienteId) _observe();
  }

  Future<void> _reprint(List<AssignedCustomerCard> cards) async {
    if (_busy) return;
    setState(() => _busy = true);
    final clienteId = widget.clienteId;
    try {
      final choice = await showDialog<(AssignedCustomerCard, String)>(
        context: context,
        builder: (_) => _ReprintOptions(cards: cards),
      );
      if (choice == null || !mounted || widget.clienteId != clienteId) return;
      final (card, paper) = choice;
      final document = await getIt<CustomerCardReprintService>().render(
        clienteId: clienteId,
        cardId: card.card.id,
        paper: paper,
      );
      if (!mounted || widget.clienteId != clienteId) return;
      await Navigator.of(context).push(
        MaterialPageRoute<void>(
          builder: (_) => CustomerCardPreviewScreen(
            document: document,
            label:
                'Reimpresión individual · ${card.card.code}\n'
                'Mismo código y diseño de emisión. Conserva sus puntos.',
            output: getIt<BarcodePrintOutput>(),
          ),
        ),
      );
    } catch (e) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text('No se pudo preparar la tarjeta: $e')),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (_cards == null) return const SizedBox.shrink();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              'Tarjeta de cliente frecuente',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            StreamBuilder<List<AssignedCustomerCard>>(
              stream: _cards,
              builder: (context, snapshot) {
                if (snapshot.hasError) {
                  return const Text('No se pudieron consultar las tarjetas.');
                }
                if (!snapshot.hasData) return const LinearProgressIndicator();
                final cards = snapshot.data!;
                if (cards.isEmpty) return const Text('Sin tarjeta asociada.');
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final card in cards)
                      Padding(
                        padding: const EdgeInsets.only(bottom: 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            SelectableText(card.card.code),
                            Text(
                              card.canReprint
                                  ? 'Asociada'
                                  : 'No disponible para reimpresión · revisar tarjeta',
                              style: Theme.of(context).textTheme.bodySmall,
                            ),
                          ],
                        ),
                      ),
                    FilledButton.icon(
                      onPressed: _busy || !cards.any((c) => c.canReprint)
                          ? null
                          : () => _reprint(cards),
                      icon: const Icon(Icons.print_outlined),
                      label: Text(_busy ? 'Preparando…' : 'Reimprimir tarjeta'),
                    ),
                    const SizedBox(height: 8),
                    const Text(
                      'Una tarjeta · Mismo código · Conserva sus puntos',
                    ),
                  ],
                );
              },
            ),
          ],
        ),
      ),
    );
  }
}

class _ReprintOptions extends StatefulWidget {
  const _ReprintOptions({required this.cards});
  final List<AssignedCustomerCard> cards;

  @override
  State<_ReprintOptions> createState() => _ReprintOptionsState();
}

class _ReprintOptionsState extends State<_ReprintOptions> {
  late AssignedCustomerCard _card = widget.cards.firstWhere(
    (c) => c.canReprint,
  );
  late String _paper = _card.snapshot.paper;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Reimprimir tarjeta'),
    scrollable: true,
    content: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      mainAxisSize: MainAxisSize.min,
      children: [
        if (widget.cards.length > 1)
          DropdownButtonFormField<AssignedCustomerCard>(
            initialValue: _card,
            isExpanded: true,
            decoration: const InputDecoration(labelText: 'Tarjeta asociada'),
            items: [
              for (final card in widget.cards)
                DropdownMenuItem(
                  value: card,
                  enabled: card.canReprint,
                  child: Text(card.card.code),
                ),
            ],
            onChanged: (value) {
              if (value != null) setState(() => _card = value);
            },
          )
        else
          Text(_card.card.code),
        const SizedBox(height: 12),
        DropdownButtonFormField<String>(
          initialValue: _paper,
          decoration: const InputDecoration(labelText: 'Papel'),
          items: const [
            DropdownMenuItem(value: 'letter', child: Text('Carta')),
            DropdownMenuItem(value: 'a4', child: Text('A4')),
          ],
          onChanged: (value) {
            if (value != null) setState(() => _paper = value);
          },
        ),
        const SizedBox(height: 12),
        const Text(
          'Se imprimirá una copia con el mismo código. '
          'Imprime a tamaño real / 100 %.',
        ),
      ],
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancelar'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop(context, (_card, _paper)),
        child: const Text('Ver tarjeta'),
      ),
    ],
  );
}
