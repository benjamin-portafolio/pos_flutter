import 'loyalty_customer_rank.dart';

class LoyaltyRankPage {
  LoyaltyRankPage({
    required List<LoyaltyCustomerRank> rows,
    required this.totalFiltered,
    required this.totalRanked,
    required this.page,
    required this.pageSize,
  }) : rows = List.unmodifiable(rows);
  final List<LoyaltyCustomerRank> rows;
  final int totalFiltered, totalRanked, page, pageSize;
}
