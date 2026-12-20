import 'package:flutter/material.dart';

import '../../../../../domain/customer_cards/loyalty_calculator.dart';
import '../../../../../domain/customer_cards/overview/loyalty_customer_rank.dart';
import '../../../../../domain/customer_cards/overview/loyalty_overview.dart';
import '../../../../../domain/customer_cards/overview/loyalty_rank_order.dart';
import '../../customer_account_display.dart';
import 'loyalty_overview_display.dart';

class LoyaltyOverviewRanking extends StatelessWidget {
  const LoyaltyOverviewRanking({
    required this.overview,
    required this.order,
    required this.searching,
    required this.onOpen,
    required this.onPage,
    super.key,
  });
  final LoyaltyOverview overview;
  final LoyaltyRankOrder order;
  final bool searching;
  final ValueChanged<LoyaltyCustomerRank> onOpen;
  final ValueChanged<int> onPage;

  bool _ready(LoyaltyCustomerRank row) =>
      overview.program != null &&
      row.currentBalance.available >=
          BigInt.from(overview.program!.targetPoints) *
              LoyaltyCalculator.atomsPerPoint;

  Widget _action(LoyaltyCustomerRank row) => TextButton(
    onPressed: () => onOpen(row),
    child: const Text('Ver cliente'),
  );

  @override
  Widget build(BuildContext context) {
    final page = overview.ranking;
    if (page.rows.isEmpty) {
      return Padding(
        padding: const EdgeInsets.symmetric(vertical: 24),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Text(
              searching
                  ? 'No hay clientes que coincidan.'
                  : overview.metrics.registeredCustomers == 0
                  ? 'Aún no hay clientes.'
                  : 'Sin compras válidas en el periodo.',
            ),
            const Text('Mostrando 0–0 de 0'),
          ],
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        LayoutBuilder(
          builder: (context, constraints) {
            if (constraints.maxWidth >= 1000) {
              return SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: DataTable(
                  columns: [
                    const DataColumn(label: Text('Puesto global')),
                    const DataColumn(label: Text('Cliente y teléfono')),
                    const DataColumn(
                      label: Text('Compras\ndel periodo'),
                      numeric: true,
                    ),
                    const DataColumn(
                      label: Text('Importe neto\nMXN del periodo'),
                      numeric: true,
                    ),
                    if (order == LoyaltyRankOrder.generatedPoints)
                      const DataColumn(
                        label: Text('Puntos generados\ndel periodo'),
                        numeric: true,
                      ),
                    const DataColumn(
                      label: Text('Disponible\nactual'),
                      numeric: true,
                    ),
                    const DataColumn(
                      label: Text('Última compra\nválida del periodo'),
                    ),
                    const DataColumn(label: Text('Acción')),
                  ],
                  dataRowMinHeight: 80,
                  dataRowMaxHeight: double.infinity,
                  rows: [
                    for (final row in page.rows)
                      DataRow(
                        key: ValueKey('loyalty_rank_${row.customerId}'),
                        cells: [
                          DataCell(Text('#${row.position}')),
                          DataCell(
                            SizedBox(
                              width: 180,
                              child: Column(
                                mainAxisSize: MainAxisSize.min,
                                mainAxisAlignment: MainAxisAlignment.center,
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Text(
                                    row.nombre,
                                    maxLines: 2,
                                    overflow: TextOverflow.ellipsis,
                                  ),
                                  Text(row.telefono ?? 'Sin teléfono'),
                                ],
                              ),
                            ),
                          ),
                          DataCell(Text('${row.purchases}')),
                          DataCell(
                            Text(CustomerAccountDisplay.money(row.netMinor)),
                          ),
                          if (order == LoyaltyRankOrder.generatedPoints)
                            DataCell(
                              Text(
                                LoyaltyCalculator.display(row.generatedAtoms),
                              ),
                            ),
                          DataCell(
                            Column(
                              mainAxisSize: MainAxisSize.min,
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.end,
                              children: [
                                Text(row.currentBalance.availableText),
                                if (_ready(row)) const Text('Puede canjear'),
                              ],
                            ),
                          ),
                          DataCell(
                            Text(
                              LoyaltyOverviewDisplay.dateTime(
                                row.lastPurchaseAt,
                              ),
                            ),
                          ),
                          DataCell(_action(row)),
                        ],
                      ),
                  ],
                ),
              );
            }
            return Column(
              children: [
                for (final row in page.rows)
                  Card(
                    key: ValueKey('loyalty_rank_${row.customerId}'),
                    child: Padding(
                      padding: const EdgeInsets.all(16),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text(
                            'Puesto global #${row.position}',
                            style: Theme.of(context).textTheme.labelLarge,
                          ),
                          Text(
                            row.nombre,
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          Text(row.telefono ?? 'Sin teléfono'),
                          const SizedBox(height: 8),
                          Text('Compras del periodo: ${row.purchases}'),
                          const Text('Importe neto MXN del periodo:'),
                          Text(CustomerAccountDisplay.money(row.netMinor)),
                          if (order == LoyaltyRankOrder.generatedPoints)
                            Text(
                              'Puntos generados del periodo: ${LoyaltyCalculator.display(row.generatedAtoms)}',
                            ),
                          Text(
                            'Disponible actual: ${row.currentBalance.availableText} puntos',
                          ),
                          if (_ready(row)) const Text('Puede canjear'),
                          Text(
                            'Última compra válida del periodo: ${LoyaltyOverviewDisplay.dateTime(row.lastPurchaseAt)}',
                          ),
                          Align(
                            alignment: Alignment.centerLeft,
                            child: _action(row),
                          ),
                        ],
                      ),
                    ),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        Text(
          'Mostrando ${page.page * page.pageSize + 1}–${page.page * page.pageSize + page.rows.length} de ${page.totalFiltered}',
        ),
        Text('${page.totalRanked} clientes en el ranking global del periodo'),
        Wrap(
          spacing: 12,
          children: [
            OutlinedButton(
              key: const Key('loyalty_previous'),
              onPressed: page.page == 0 ? null : () => onPage(page.page - 1),
              child: const Text('Anterior'),
            ),
            OutlinedButton(
              key: const Key('loyalty_next'),
              onPressed: (page.page + 1) * page.pageSize >= page.totalFiltered
                  ? null
                  : () => onPage(page.page + 1),
              child: const Text('Siguiente'),
            ),
          ],
        ),
      ],
    );
  }
}
