import 'package:flutter/material.dart';
import '../../../../core/di/injection.dart';
import '../../../../application/sync/projections/customer_loyalty_store.dart';
import '../../../../application/sync/projections/customer_card_store.dart';
import '../../../../domain/customer_cards/loyalty_balance.dart';
import '../../../../domain/customer_cards/loyalty_calculator.dart';
import '../../../../domain/repositories/cliente_repository.dart';
import '../../../../domain/ventas/sale_draft.dart';
import '../../../../domain/clientes/cliente.dart';

class CustomerLoyaltyPanel extends StatefulWidget {
  const CustomerLoyaltyPanel({
    required this.clienteId,
    this.draft,
    this.saleId,
    this.showHistory = false,
    super.key,
  });
  final String clienteId;
  final SaleDraft? draft;
  final String? saleId;
  final bool showHistory;
  @override
  State<CustomerLoyaltyPanel> createState() => _CustomerLoyaltyPanelState();
}

class _CustomerLoyaltyPanelState extends State<CustomerLoyaltyPanel> {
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
                    Text('Puntos disponibles: ${b.availableText}'),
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
              StreamBuilder<List<Map<String, Object?>>>(
                stream: store.watchMovements(widget.clienteId),
                builder: (context, s) => Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    for (final m in (s.data ?? []).where(
                      (m) =>
                          widget.saleId == null ||
                          m['sale_id'] == widget.saleId,
                    ))
                      Text(
                        '${m['kind'] == 'earn' ? 'Compra' : 'Devolución'}: ${LoyaltyCalculator.display(BigInt.parse(m['points_atoms'] as String))} puntos · ${switch (m['state']) {
                          'available' => 'disponibles',
                          'credit_pending' => 'pendientes de liquidación',
                          _ => 'en revisión',
                        }}${m['partial_cost'] == true ? ' · cálculo parcial' : ''}',
                      ),
                  ],
                ),
              ),
          ],
        ),
      ),
    );
  }
}
