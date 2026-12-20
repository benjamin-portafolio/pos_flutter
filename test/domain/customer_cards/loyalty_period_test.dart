import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_overview_query.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_period.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_rank_order.dart';

void main() {
  test('mes/hoy/30 días usan calendario local y corte controlado', () {
    final now = DateTime(2026, 12, 19, 12);
    final month = const LoyaltyPeriod.thisMonth().resolve(now);
    expect(month.start, DateTime(2026, 12));
    expect(month.endExclusive, DateTime(2026, 12, 20));
    expect(month.contains(month.start), isTrue);
    expect(month.contains(now), isTrue);
    expect(month.contains(now.add(const Duration(microseconds: 1))), isFalse);
    expect(month.contains(month.endExclusive), isFalse);
    expect(
      const LoyaltyPeriod.today().resolve(now).start,
      DateTime(2026, 12, 19),
    );
    expect(
      const LoyaltyPeriod.last30Days().resolve(now).start,
      DateTime(2026, 11, 20),
    );
  });
  test(
    'personalizado incluye último día y cruza año/bisiesto sin sumar 24 h',
    () {
      final period = LoyaltyPeriod.custom(
        firstDay: DateTime(2024, 2, 28, 15),
        lastDay: DateTime(2024, 2, 29, 9),
      ).resolve(DateTime(2026));
      expect(period.start, DateTime(2024, 2, 28));
      expect(period.endExclusive, DateTime(2024, 3));
      expect(period.contains(DateTime(2024, 2, 29, 23, 59, 59)), isTrue);
      expect(period.contains(DateTime(2024, 3)), isFalse);
      final month = const LoyaltyPeriod.thisMonth().resolve(
        DateTime(2027, 1, 1),
      );
      expect(month.start, DateTime(2027));
      expect(month.endExclusive, DateTime(2027, 1, 2));
    },
  );
  test(
    'instantes UTC se comparan en zona local y rangos inválidos se rechazan',
    () {
      final now = DateTime(2026, 12, 19, 12);
      final period = const LoyaltyPeriod.today().resolve(now.toUtc());
      expect(period.start, DateTime(2026, 12, 19));
      expect(period.contains(DateTime(2026, 12, 19).toUtc()), isTrue);
      expect(
        () => LoyaltyPeriod.custom(
          firstDay: DateTime(2026, 12, 20),
          lastDay: DateTime(2026, 12, 19),
        ),
        throwsArgumentError,
      );
    },
  );
  test(
    'cambiar filtros reinicia página; paginar conserva filtros y tamaño',
    () {
      final query = LoyaltyOverviewQuery(page: 3, pageSize: 5, search: 'Ana');
      expect(query.withFilters(search: '5500').page, 0);
      expect(query.withFilters(order: LoyaltyRankOrder.netAmount).page, 0);
      expect(query.withFilters(period: const LoyaltyPeriod.today()).page, 0);
      final next = query.atPage(4);
      expect(next.search, 'Ana');
      expect(next.page, 4);
      expect(next.pageSize, 5);
      expect(() => query.atPage(-1), throwsArgumentError);
      expect(() => LoyaltyOverviewQuery(pageSize: 0), throwsArgumentError);
    },
  );
}
