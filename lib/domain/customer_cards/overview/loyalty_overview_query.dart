import 'loyalty_period.dart';
import 'loyalty_rank_order.dart';

/// Filtros inmutables de una suscripción. Buscar/ordenar inicia otra en página 0.
class LoyaltyOverviewQuery {
  LoyaltyOverviewQuery({
    this.period = const LoyaltyPeriod.thisMonth(),
    this.search = '',
    this.order = LoyaltyRankOrder.purchases,
    this.page = 0,
    this.pageSize = 10,
  }) {
    if (page < 0 || pageSize < 1) throw ArgumentError('Paginación inválida.');
  }

  /// Los cambios del conjunto/orden reinician página; los indicadores no usan search.
  LoyaltyOverviewQuery withFilters({
    LoyaltyPeriod? period,
    String? search,
    LoyaltyRankOrder? order,
  }) => LoyaltyOverviewQuery(
    period: period ?? this.period,
    search: search ?? this.search,
    order: order ?? this.order,
    pageSize: pageSize,
  );
  LoyaltyOverviewQuery atPage(int page) => LoyaltyOverviewQuery(
    period: period,
    search: search,
    order: order,
    page: page,
    pageSize: pageSize,
  );
  final LoyaltyPeriod period;
  final String search;
  final LoyaltyRankOrder order;
  final int page, pageSize;
}
