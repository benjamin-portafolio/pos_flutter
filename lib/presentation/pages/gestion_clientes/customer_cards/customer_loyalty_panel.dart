import 'package:flutter/material.dart';
import '../../../../core/di/injection.dart';
import '../../../../application/sync/projections/customer_loyalty_store.dart';
import '../../../../application/sync/projections/customer_card_store.dart';
import '../../../../domain/customer_cards/loyalty_balance.dart';
import '../../../../domain/customer_cards/loyalty_calculator.dart';
import '../../../../domain/repositories/cliente_repository.dart';
import '../../../../domain/ventas/sale_draft.dart';
import '../../../../domain/clientes/cliente.dart';
import '../../../../application/commands/customer_cards/customer_loyalty_command_service.dart';
import '../../../../application/sync/projections/loyalty_program_projection.dart';
import 'loyalty_redemption_dialog.dart';

class CustomerLoyaltyPanel extends StatefulWidget {
  const CustomerLoyaltyPanel({
    required this.clienteId,
    this.draft,
    this.saleId,
    this.showHistory = false,
    this.collapsibleHistory = false,
    super.key,
  });
  final String clienteId;
  final SaleDraft? draft;
  final String? saleId;
  final bool showHistory;
  final bool collapsibleHistory;
  @override
  State<CustomerLoyaltyPanel> createState() => _CustomerLoyaltyPanelState();
}

class _CustomerLoyaltyPanelState extends State<CustomerLoyaltyPanel> {
  bool _redemptionOpen = false;
  Future<void> _redeem(LoyaltyProgramProjection program) async {
    if (_redemptionOpen) return;
    setState(() => _redemptionOpen = true);
    try {
      final confirmed = await showDialog<bool>(
        context: context,
        barrierDismissible: false,
        builder: (_) => LoyaltyRedemptionDialog(
          clienteId: widget.clienteId,
          program: program,
        ),
      );
      if (confirmed == true && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              'Canje registrado: ${program.program!.targetPoints} puntos · ${program.program!.benefit}',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _redemptionOpen = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    if (!getIt.isRegistered<CustomerLoyaltyStore>()) {
      return const SizedBox.shrink();
    }
    final store = getIt<CustomerLoyaltyStore>();
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.showHistory)
              Text(
                'Cliente frecuente',
                style: Theme.of(context).textTheme.titleMedium,
              ),
            StreamBuilder<List<Cliente>>(
              stream: getIt<ClienteRepository>().watchClientes(),
              builder: (context, s) => Text(
                'Cliente: ${s.data?.where((c) => c.id == widget.clienteId).firstOrNull?.nombre ?? '…'}',
              ),
            ),
            StreamBuilder<LoyaltyBalance>(
              stream: store.watchBalance(widget.clienteId),
              builder: (context, s) {
                if (s.hasError) {
                  return const Text('No se pudieron consultar los puntos.');
                }
                final b = s.data;
                if (b == null) return const LinearProgressIndicator();
                return Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Puntos disponibles: ${b.availableText}',
                      style: widget.showHistory
                          ? Theme.of(context).textTheme.headlineSmall
                          : null,
                    ),
                    if (b.pending != BigInt.zero)
                      Text('Pendientes de liquidación: ${b.pendingText}'),
                    if (b.blocked != BigInt.zero)
                      Text('Puntos en revisión: ${b.blockedText}'),
                    FutureBuilder(
                      future: getIt<CustomerCardStore>().program(),
                      builder: (context, p) {
                        final program = p.data?.program;
                        if (program == null) return const SizedBox.shrink();
                        final target =
                            BigInt.from(program.targetPoints) *
                            LoyaltyCalculator.atomsPerPoint;
                        final ratio = target == BigInt.zero
                            ? 0.0
                            : (b.available.toDouble() / target.toDouble())
                                  .clamp(0.0, 1.0);
                        var margin = BigInt.zero, partial = false;
                        for (final l in widget.draft?.items ?? []) {
                          if (l.standardCostMinor == null) {
                            partial = true;
                            continue;
                          }
                          margin +=
                              BigInt.from(l.totalMinor) -
                              LoyaltyCalculator.cost(
                                costMinor: l.standardCostMinor!,
                                quantity:
                                    l.quantity ?? l.measuredQuantityAtomic!,
                                reference: l.quantity == null
                                    ? l.priceReferenceQuantityAtomic!
                                    : 1,
                              );
                        }
                        return Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'Meta: ${program.targetPoints} · ${program.benefit}',
                            ),
                            LinearProgressIndicator(value: ratio),
                            if (b.available >= target)
                              const Text('Meta alcanzada'),
                            if (widget.showHistory && b.available < target)
                              Text(
                                'Faltan ${LoyaltyCalculator.display(target - b.available)} puntos para el beneficio.',
                              ),
                            if (b.available >= target &&
                                widget.saleId == null &&
                                p.data!.active &&
                                p.data!.lastEventId != null &&
                                getIt
                                    .isRegistered<
                                      CustomerLoyaltyCommandService
                                    >()) ...[
                              const SizedBox(height: 8),
                              FilledButton.icon(
                                onPressed: _redemptionOpen
                                    ? null
                                    : () => _redeem(p.data!),
                                icon: const Icon(Icons.redeem),
                                label: Text(
                                  'Canjear ${program.targetPoints} puntos',
                                ),
                              ),
                            ],
                            if (widget.draft != null)
                              Text(
                                'Esta compra: ${LoyaltyCalculator.display(LoyaltyCalculator.points(margin, program.rateMicros))} puntos estimados${partial ? ' · cálculo parcial: faltan costos' : ''}',
                              ),
                          ],
                        );
                      },
                    ),
                  ],
                );
              },
            ),
            if (widget.showHistory || widget.saleId != null)
              _history(
                StreamBuilder<List<Map<String, Object?>>>(
                  stream: store.watchMovements(widget.clienteId),
                  builder: (context, s) {
                    if (s.hasError) {
                      return const Text(
                        'No se pudieron consultar los movimientos.',
                      );
                    }
                    if (!s.hasData) return const LinearProgressIndicator();
                    final movements = s.data!.where(
                      (m) =>
                          widget.saleId == null ||
                          m['sale_id'] == widget.saleId,
                    );
                    if (movements.isEmpty) {
                      return const Text('Sin movimientos de puntos.');
                    }
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        for (final m in movements)
                          Text(
                            '${switch (m['kind']) {
                              'earn' => 'Compra',
                              'redeem' => 'Canje',
                              _ => 'Devolución',
                            }}: ${LoyaltyCalculator.display(BigInt.parse(m['points_atoms'] as String))} puntos · ${switch (m['state']) {
                              'available' => m['kind'] == 'redeem' ? 'canjeados${m['delivery_status'] == 'pending' ? ' · pendiente de sincronizar' : ''}' : 'disponibles',
                              'credit_pending' => 'pendientes de liquidación',
                              'redemption_conflict' => 'canje no aplicado · revisar incidencia',
                              _ => 'en revisión',
                            }}${m['kind'] == 'redeem' ? ' · ${m['benefit']} · ${MaterialLocalizations.of(context).formatShortDate(DateTime.fromMillisecondsSinceEpoch(m['occurred_at_ms'] as int))}' : ''}${m['partial_cost'] == true ? ' · cálculo parcial' : ''}',
                          ),
                      ],
                    );
                  },
                ),
              ),
          ],
        ),
      ),
    );
  }

  Widget _history(Widget child) => widget.collapsibleHistory
      ? ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('Ver movimientos'),
          children: [child],
        )
      : child;
}
