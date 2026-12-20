import 'dart:async';

import 'package:pos_flutter/domain/customer_cards/loyalty_balance.dart';
import 'package:pos_flutter/domain/customer_cards/loyalty_program.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_customer_rank.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_overview.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_overview_metrics.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_overview_query.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_rank_page.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_read_context.dart';
import 'package:pos_flutter/domain/repositories/loyalty_overview_repository.dart';

/// Control explícito de entregas tardías, errores y cancelaciones de la UI.
class LoyaltyOverviewUiFixture implements LoyaltyOverviewRepository {
  final queries = <LoyaltyOverviewQuery>[];
  final controllers = <StreamController<LoyaltyOverview>>[];
  int cancellations = 0;
  Future<void>? cancelGate;
  bool automatic = false;

  @override
  Stream<LoyaltyOverview> watchOverview(LoyaltyOverviewQuery query) {
    queries.add(query);
    late StreamController<LoyaltyOverview> controller;
    controller = StreamController<LoyaltyOverview>(
      sync: true,
      onListen: () {
        if (automatic) controller.add(overviewFixture(query: query));
      },
      onCancel: () {
        cancellations++;
        return cancelGate;
      },
    );
    controllers.add(controller);
    return controller.stream;
  }

  void emit(LoyaltyOverview value) => controllers.last.add(value);
  Future<void> close() async {
    for (final controller in controllers) {
      await controller.close();
    }
  }
}

LoyaltyOverview overviewFixture({
  LoyaltyOverviewQuery? query,
  bool program = true,
  bool serverSync = false,
  bool received = true,
  int registered = 12,
  int earning = 2,
  int generatedPoints = 30,
  int redemptions = 1,
  int redeemedPoints = 5,
  int evaluated = 3,
  int? total,
  int totalRanked = 12,
  int? page,
  List<LoyaltyCustomerRank>? rows,
  String name = 'José Álvarez',
}) {
  final q = query ?? LoyaltyOverviewQuery();
  final now = DateTime(2026, 12, 19, 12, 30);
  final balance = LoyaltyBalance(
    available: BigInt.from(-123456789),
    pending: BigInt.from(200000000),
    blocked: BigInt.from(300000000),
  );
  return LoyaltyOverview(
    period: q.period.resolve(now),
    program: program
        ? LoyaltyProgram(
            name: 'Club del café',
            rateMicros: 1000000,
            targetPoints: 5,
            benefit: 'Un café de especialidad',
          )
        : null,
    metrics: LoyaltyOverviewMetrics(
      registeredCustomers: registered,
      earningCustomers: earning,
      generatedAtoms: BigInt.from(generatedPoints) * BigInt.from(100000000),
      evaluatedPurchases: evaluated,
      readyCustomers: program ? 1 : null,
      redeemedAtoms: BigInt.from(redeemedPoints) * BigInt.from(100000000),
      redemptions: redemptions,
      currentBalance: balance,
    ),
    ranking: LoyaltyRankPage(
      rows: rows ?? [rankFixture(name: name)],
      totalFiltered: total ?? 12,
      totalRanked: totalRanked,
      page: page ?? q.page,
      pageSize: 10,
    ),
    context: LoyaltyReadContext(
      serverSync: serverSync,
      observedAt: now,
      lastFullPullAt: serverSync && received
          ? DateTime(2026, 12, 18, 16, 45)
          : null,
    ),
  );
}

LoyaltyCustomerRank rankFixture({
  String id = 'customer',
  String name = 'José Álvarez',
  String phone = '+52 (55) 0000-0103',
  int position = 12,
}) => LoyaltyCustomerRank(
  customerId: id,
  nombre: name,
  telefono: phone,
  purchases: 3,
  netMinor: BigInt.parse('-18014398509481982'),
  generatedAtoms: BigInt.parse('900719925474099112345678'),
  currentBalance: LoyaltyBalance(
    available: BigInt.from(600000000),
    pending: BigInt.zero,
    blocked: BigInt.zero,
  ),
  lastPurchaseAt: DateTime(2026, 12, 18, 11, 20),
  position: position,
);
