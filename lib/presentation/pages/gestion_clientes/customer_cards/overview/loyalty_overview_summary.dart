import 'package:flutter/material.dart';

import '../../../../../domain/customer_cards/loyalty_calculator.dart';
import '../../../../../domain/customer_cards/overview/loyalty_overview.dart';
import 'loyalty_overview_display.dart';

class LoyaltyOverviewSummary extends StatelessWidget {
  const LoyaltyOverviewSummary({required this.overview, super.key});
  final LoyaltyOverview overview;

  @override
  Widget build(BuildContext context) {
    final m = overview.metrics;
    final period = overview.period;
    final read = overview.context;
    final averageHelp =
        '${m.evaluatedPurchases} compras evaluadas. '
        'Incluye compras de cero puntos; excluye pendientes de liquidación y '
        'puntos en revisión. Promedio bruto antes de devoluciones y anulaciones.';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          'Fechas del periodo: ${LoyaltyOverviewDisplay.date(period.start)} – '
          '${LoyaltyOverviewDisplay.date(DateTime(period.endExclusive.year, period.endExclusive.month, period.endExclusive.day - 1))}',
        ),
        Text(
          'Corte de consulta: ${LoyaltyOverviewDisplay.dateTime(period.asOf)}',
        ),
        const SizedBox(height: 16),
        LayoutBuilder(
          builder: (context, constraints) {
            final columns = constraints.maxWidth >= 1100
                ? 4
                : constraints.maxWidth >= 600
                ? 2
                : 1;
            final items = [
              (
                'Clientes registrados',
                '${m.registeredCustomers}',
                'Total actual',
              ),
              (
                'Clientes que acumularon en el periodo',
                '${m.earningCustomers}',
                'Periodo de compra',
              ),
              (
                'Promedio de puntos por compra',
                m.average == null
                    ? 'Sin compras evaluadas'
                    : '${LoyaltyOverviewDisplay.average(m.average!)} puntos',
                averageHelp,
              ),
              (
                'Clientes listos para canjear actualmente',
                m.readyCustomers?.toString() ?? 'Sin meta configurada',
                'Saldo actual y meta vigente',
              ),
            ];
            return Wrap(
              spacing: 12,
              runSpacing: 12,
              children: [
                for (final item in items)
                  SizedBox(
                    width:
                        (constraints.maxWidth - (columns - 1) * 12) / columns,
                    child: Card(
                      margin: EdgeInsets.zero,
                      child: Padding(
                        padding: const EdgeInsets.all(16),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.$1,
                              style: Theme.of(context).textTheme.titleSmall,
                            ),
                            const SizedBox(height: 8),
                            Text(
                              item.$2,
                              style: Theme.of(context).textTheme.headlineSmall,
                            ),
                            const SizedBox(height: 8),
                            Text(item.$3),
                          ],
                        ),
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 20),
        Text(
          'Actividad del periodo',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        Text(
          'Puntos generados: ${LoyaltyCalculator.display(m.generatedAtoms)}',
        ),
        Text(
          'Puntos canjeados: ${LoyaltyCalculator.display(m.redeemedAtoms)} · ${m.redemptions} canjes',
        ),
        const Text(
          'Promedio y generados brutos antes de devoluciones y anulaciones.',
        ),
        const SizedBox(height: 16),
        Text(
          'Saldos acumulados actuales',
          style: Theme.of(context).textTheme.titleLarge,
        ),
        Text(
          'Saldo disponible actual: ${m.currentBalance.availableText} puntos',
        ),
        Text(
          'Pendientes de liquidación: ${m.currentBalance.pendingText} puntos',
        ),
        Text('Puntos en revisión: ${m.currentBalance.blockedText} puntos'),
        const Text(
          'Los saldos actuales no cambian al seleccionar otro periodo. Pendientes y revisión se muestran separados del disponible.',
        ),
        const SizedBox(height: 16),
        Text(
          read.serverSync
              ? 'Datos conocidos por este dispositivo'
              : 'Datos de este dispositivo',
        ),
        if (read.serverSync) ...[
          Text(
            read.lastFullPullAt == null
                ? 'Sin recepción registrada'
                : 'Última recepción de datos: ${LoyaltyOverviewDisplay.dateTime(read.lastFullPullAt!)}',
          ),
          const Text('La recepción no garantiza un saldo global actualizado.'),
        ],
      ],
    );
  }
}
