import '../customer_cards/overview/loyalty_overview.dart';
import '../customer_cards/overview/loyalty_overview_query.dart';

/// Lectura reactiva exclusivamente local. Cancelar libera sus observadores.
/// Cada query posee su stream; al reemplazar filtros, cancelar el anterior.
abstract interface class LoyaltyOverviewRepository {
  Stream<LoyaltyOverview> watchOverview(LoyaltyOverviewQuery query);
}
