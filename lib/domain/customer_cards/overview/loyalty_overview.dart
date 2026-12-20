import '../loyalty_program.dart';
import 'loyalty_overview_metrics.dart';
import 'loyalty_period_window.dart';
import 'loyalty_rank_page.dart';
import 'loyalty_read_context.dart';

class LoyaltyOverview {
  const LoyaltyOverview({
    required this.period,
    required this.program,
    required this.metrics,
    required this.ranking,
    required this.context,
  });
  final LoyaltyPeriodWindow period;
  final LoyaltyProgram? program;
  final LoyaltyOverviewMetrics metrics;
  final LoyaltyRankPage ranking;
  final LoyaltyReadContext context;
}
