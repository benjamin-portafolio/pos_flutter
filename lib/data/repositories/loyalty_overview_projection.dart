import '../../domain/clientes/cliente_search_query.dart';
import '../../domain/customer_cards/overview/loyalty_customer_rank.dart';
import '../../domain/customer_cards/overview/loyalty_overview.dart';
import '../../domain/customer_cards/overview/loyalty_overview_query.dart';
import '../../domain/customer_cards/overview/loyalty_rank_order.dart';
import '../../domain/customer_cards/overview/loyalty_rank_page.dart';
import '../../domain/customer_cards/overview/loyalty_read_context.dart';
import 'loyalty_overview_read_task.dart';

/// Proyecta búsqueda/orden/página sobre un cálculo íntegro de la misma revisión.
/// Solo transporta a UI la página solicitada, con indicadores sin filtrar.
class LoyaltyOverviewProjection {
  const LoyaltyOverviewProjection(this.source, this.query, this.now);
  final LoyaltyOverviewReadResult source;
  final LoyaltyOverviewQuery query;
  final DateTime now;

  LoyaltyOverviewReadResult call() {
    final base = source.overview;
    final ranked = base.ranking.rows.toList();
    final names = {
      for (final row in ranked)
        row.customerId: ClienteSearchQuery.normalizeName(row.nombre),
    };
    ranked.sort((a, b) {
      final primary = switch (query.order) {
        LoyaltyRankOrder.purchases => b.purchases.compareTo(a.purchases),
        LoyaltyRankOrder.netAmount => b.netMinor.compareTo(a.netMinor),
        LoyaltyRankOrder.generatedPoints => b.generatedAtoms.compareTo(
          a.generatedAtoms,
        ),
      };
      if (primary != 0) return primary;
      final name = names[a.customerId]!.compareTo(names[b.customerId]!);
      return name != 0 ? name : a.customerId.compareTo(b.customerId);
    });
    final search = ClienteSearchQuery(query.search);
    final offset = BigInt.from(query.page) * BigInt.from(query.pageSize);
    final end = offset + BigInt.from(query.pageSize);
    final rows = <LoyaltyCustomerRank>[];
    var filtered = 0;
    for (var i = 0; i < ranked.length; i++) {
      final r = ranked[i];
      if (!search.matches(nombre: r.nombre, telefono: r.telefono)) continue;
      final index = BigInt.from(filtered++);
      if (index < offset || index >= end) continue;
      rows.add(
        LoyaltyCustomerRank(
          customerId: r.customerId,
          nombre: r.nombre,
          telefono: r.telefono,
          purchases: r.purchases,
          netMinor: r.netMinor,
          generatedAtoms: r.generatedAtoms,
          currentBalance: r.currentBalance,
          lastPurchaseAt: r.lastPurchaseAt,
          position: i + 1,
        ),
      );
    }
    return (
      overview: LoyaltyOverview(
        period: query.period.resolve(now),
        program: base.program,
        metrics: base.metrics,
        ranking: LoyaltyRankPage(
          rows: rows,
          totalFiltered: filtered,
          totalRanked: ranked.length,
          page: query.page,
          pageSize: query.pageSize,
        ),
        context: LoyaltyReadContext(
          serverSync: base.context.serverSync,
          observedAt: now,
          lastFullPullAt: base.context.lastFullPullAt,
        ),
      ),
      nextRefresh: source.nextRefresh,
      sourceStamp: source.sourceStamp,
    );
  }
}
