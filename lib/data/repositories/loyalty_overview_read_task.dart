import 'dart:convert';

import 'package:drift/drift.dart';

import '../../application/config/app_config.dart';
import '../../application/sync/payloads/devolucion_venta_registrada_payload.dart';
import '../../application/sync/payloads/loyalty_points_redeemed_payload.dart';
import '../../application/sync/payloads/sale_adjustment_payload.dart';
import '../../application/sync/payloads/venta_anulada_payload.dart';
import '../../application/sync/payloads/venta_confirmada_payload.dart';
import '../../domain/clientes/cliente_search_query.dart';
import '../../domain/customer_cards/loyalty_balance.dart';
import '../../domain/customer_cards/loyalty_calculator.dart';
import '../../domain/customer_cards/loyalty_program.dart';
import '../../domain/customer_cards/overview/loyalty_customer_rank.dart';
import '../../domain/customer_cards/overview/loyalty_overview.dart';
import '../../domain/customer_cards/overview/loyalty_overview_metrics.dart';
import '../../domain/customer_cards/overview/loyalty_overview_query.dart';
import '../../domain/customer_cards/overview/loyalty_rank_order.dart';
import '../../domain/customer_cards/overview/loyalty_rank_page.dart';
import '../../domain/customer_cards/overview/loyalty_read_context.dart';
import '../local/drift/app_database.dart';
import 'confirmed_sale_repository_impl.dart';

/// Solo DTOs enviables entre isolates; nunca captura una base o widgets.
typedef LoyaltyOverviewReadResult = ({
  LoyaltyOverview overview,
  DateTime nextRefresh,
  String? sourceStamp,
});

/// La lectura y toda la materialización/decodificación comparten un snapshot
/// SQLite coherente en el worker. Devuelve indicadores y filas del ranking,
/// sin payloads/filas SQL. El lector reutiliza una revisión y proyecta páginas.
class LoyaltyOverviewReadTask {
  const LoyaltyOverviewReadTask({
    required this.query,
    required this.mode,
    required this.now,
  });
  final LoyaltyOverviewQuery query;
  final AppMode mode;
  final DateTime now;

  Future<LoyaltyOverviewReadResult> call(AppDatabase db) async {
    await db.executor.ensureOpen(db);
    // Drift 2.35 no espera el close remoto de exclusively(). Este worker debe
    // liberar la reserva ANTES de que computeWithDatabase cierre su canal.
    // Es una vista del mismo executor SQLite, no otra base ni conexión física.
    final exclusive = db.executor.beginExclusive();
    final reader = _ReadContext(db, exclusive);
    try {
      await reader.customStatement('BEGIN DEFERRED');
      try {
        final stamp = await readLoyaltyOverviewSourceStamp(reader);
        final value = await _read(db, reader);
        await reader.customStatement('COMMIT');
        return (
          overview: value.overview,
          nextRefresh: value.nextRefresh,
          sourceStamp: stamp,
        );
      } catch (_) {
        await reader.customStatement('ROLLBACK');
        rethrow;
      }
    } finally {
      await exclusive.close();
    }
  }

  Future<LoyaltyOverviewReadResult> _read(
    AppDatabase db,
    DatabaseConnectionUser reader,
  ) async {
    final period = query.period.resolve(now);
    var nextRefresh = DateTime(now.year, now.month, now.day + 1);
    void wakeAt(DateTime instant) {
      if (instant.isAfter(now) && instant.isBefore(nextRefresh)) {
        nextRefresh = instant;
      }
    }

    // Cada origen se lee una vez, sin unir líneas/tarjetas ni sumar en SQL.
    final customers = await reader.select(db.clientes).get();
    final sales = await (reader.select(
      db.sales,
    )..where((t) => t.status.equals('confirmada'))).get();
    final events =
        await (reader.select(db.events)..where(
              (t) => t.eventType.isIn([
                VentaConfirmadaPayload.eventType,
                LoyaltyPointsRedeemedPayload.eventType,
                VentaAnuladaPayload.eventType,
                DevolucionVentaRegistradaPayload.eventType,
              ]),
            ))
            .get();
    final movements = await reader.select(db.loyaltyMovements).get();
    final adjustments = await (reader.select(
      db.saleAdjustments,
    )..where((t) => t.commercialActive.equals(true))).get();
    final programRow = await reader
        .select(db.loyaltyPrograms)
        .getSingleOrNull();
    final program =
        programRow?.active == true && programRow?.programJson != null
        ? LoyaltyProgram.fromJson(_json(programRow!.programJson!))
        : null;
    final checkpoint = mode == AppMode.serverSync
        ? await (reader.select(db.syncCheckpoints)..where(
                (t) => t.checkpointId.equals(
                  SyncCheckpointDao.fullPullCheckpointId,
                ),
              ))
              .getSingleOrNull()
        : null;
    final byEvent = {for (final e in events) e.eventId: e};
    final originals = <String, EventRecord>{};
    for (final sale in sales) {
      final e = byEvent[sale.createdEventId];
      if (_usable(e) &&
          e!.eventType == VentaConfirmadaPayload.eventType &&
          e.aggregateId == sale.id) {
        originals[sale.id] = e;
        wakeAt(e.createdAtLocal);
      }
    }
    final balances = <String, _Balance>{};
    _Balance balance(String id) => balances.putIfAbsent(id, _Balance.new);
    final generatedByCustomer = <String, BigInt>{};
    final earning = <String>{};
    var generated = BigInt.zero, redeemed = BigInt.zero;
    var evaluated = 0, redemptions = 0;
    for (final m in movements) {
      final points = BigInt.parse(m.pointsAtoms);
      // Igual al libro actual de la ficha, sin filtro temporal ni truncar negativos.
      balance(m.clienteId).add(m.state, points);
      final original = originals[m.saleId];
      if (m.kind != 'earn' ||
          m.state != 'available' ||
          original == null ||
          m.id != original.eventId ||
          !period.contains(original.createdAtLocal)) {
        continue;
      }
      evaluated++;
      generated += points;
      generatedByCustomer.update(
        m.clienteId,
        (n) => n + points,
        ifAbsent: () => points,
      );
      if (points > BigInt.zero) earning.add(m.clienteId);
    }
    for (final event in events) {
      if (event.eventType != LoyaltyPointsRedeemedPayload.eventType ||
          event.aggregateType != LoyaltyPointsRedeemedPayload.aggregateType ||
          !_usable(event)) {
        continue;
      }
      final p = LoyaltyPointsRedeemedPayload.fromJson(_json(event.payload));
      // El saldo de ficha identifica el titular por aggregate_id del sobre.
      balance(event.aggregateId).add('available', -p.pointsAtoms);
      final at = DateTime.fromMillisecondsSinceEpoch(
        p.occurredAtMs,
        isUtc: true,
      );
      wakeAt(at);
      if (period.contains(at)) {
        redemptions++;
        redeemed += p.pointsAtoms;
      }
    }
    final bySale = <String, List<SaleAdjustmentRow>>{};
    for (final a in adjustments) {
      if (_usable(byEvent[a.eventId]) &&
          a.confirmationEventId == originals[a.saleId]?.eventId) {
        bySale.putIfAbsent(a.saleId, () => []).add(a);
      }
    }
    final purchases = <String, _Purchases>{};
    for (final event in originals.values) {
      if (!period.contains(event.createdAtLocal)) continue;
      // Mismo lector tipado y fecha/compatibilidad histórica de ventas existentes.
      final sale = ConfirmedSaleRepositoryImpl.fromEvent(
        SaleAdjustmentDao.event(event),
      );
      if (sale.clienteId == null) continue;
      final returned = <String, BigInt>{};
      var net = BigInt.from(sale.totalMinor), voided = false;
      for (final a in bySale[sale.id] ?? <SaleAdjustmentRow>[]) {
        final p = SaleAdjustmentPayload.fromJson(_json(a.payloadJson));
        voided = voided || p.kind == 'void';
        net -= BigInt.from(p.totalMinor);
        for (final l in p.lines) {
          returned.update(
            l.saleItemId,
            (n) => n + BigInt.from(l.quantityAtomic),
            ifAbsent: () => BigInt.from(l.quantityAtomic),
          );
        }
      }
      // Importe cero no implica devolución total: se comprueba mercancía remanente.
      final fullyReturned = sale.items.every(
        (l) =>
            (returned[l.id] ?? BigInt.zero) >=
            BigInt.from(l.quantity ?? l.measuredQuantityAtomic!),
      );
      if (voided || fullyReturned) continue;
      purchases
          .putIfAbsent(sale.clienteId!, _Purchases.new)
          .add(net, sale.createdAt);
    }
    final ranked = customers
        .where((c) => c.active && purchases.containsKey(c.id))
        .toList();
    final normalizedNames = {
      for (final c in ranked) c.id: ClienteSearchQuery.normalizeName(c.nombre),
    };
    ranked.sort((a, b) {
      final pa = purchases[a.id]!, pb = purchases[b.id]!;
      final primary = switch (query.order) {
        LoyaltyRankOrder.purchases => pb.count.compareTo(pa.count),
        LoyaltyRankOrder.netAmount => pb.net.compareTo(pa.net),
        LoyaltyRankOrder.generatedPoints =>
          (generatedByCustomer[b.id] ?? BigInt.zero).compareTo(
            generatedByCustomer[a.id] ?? BigInt.zero,
          ),
      };
      if (primary != 0) return primary;
      final name = normalizedNames[a.id]!.compareTo(normalizedNames[b.id]!);
      return name != 0 ? name : a.id.compareTo(b.id);
    });
    final search = ClienteSearchQuery(query.search);
    // Cuenta todo el conjunto filtrado y conserva puestos globales, pero solo
    // materializa los modelos de la página. BigInt evita overflow de offset.
    final offset = BigInt.from(query.page) * BigInt.from(query.pageSize);
    final end = offset + BigInt.from(query.pageSize);
    final rows = <LoyaltyCustomerRank>[];
    var totalFiltered = 0;
    for (var i = 0; i < ranked.length; i++) {
      final c = ranked[i], p = purchases[c.id]!;
      if (!search.matches(nombre: c.nombre, telefono: c.telefono)) continue;
      final position = BigInt.from(totalFiltered++);
      if (position < offset || position >= end) continue;
      rows.add(
        LoyaltyCustomerRank(
          customerId: c.id,
          nombre: c.nombre,
          telefono: c.telefono,
          purchases: p.count,
          netMinor: p.net,
          generatedAtoms: generatedByCustomer[c.id] ?? BigInt.zero,
          currentBalance: balance(c.id).value,
          lastPurchaseAt: p.last!,
          position: i + 1,
        ),
      );
    }
    final total = _Balance();
    for (final b in balances.values) {
      total.available += b.available;
      total.pending += b.pending;
      total.blocked += b.blocked;
    }
    final target = program == null
        ? null
        : BigInt.from(program.targetPoints) * LoyaltyCalculator.atomsPerPoint;
    final ready = target == null
        ? null
        : customers
              .where((c) => c.active && balance(c.id).available >= target)
              .length;
    return (
      overview: LoyaltyOverview(
        period: period,
        program: program,
        metrics: LoyaltyOverviewMetrics(
          registeredCustomers: customers.length,
          earningCustomers: earning.length,
          generatedAtoms: generated,
          evaluatedPurchases: evaluated,
          readyCustomers: ready,
          redeemedAtoms: redeemed,
          redemptions: redemptions,
          currentBalance: total.value,
        ),
        ranking: LoyaltyRankPage(
          rows: rows,
          totalFiltered: totalFiltered,
          totalRanked: ranked.length,
          page: query.page,
          pageSize: query.pageSize,
        ),
        context: LoyaltyReadContext(
          serverSync: mode == AppMode.serverSync,
          observedAt: now,
          lastFullPullAt: checkpoint?.lastFullPullAt,
        ),
      ),
      nextRefresh: nextRefresh,
      sourceStamp: null,
    );
  }

  static bool _usable(EventRecord? e) =>
      e != null &&
      e.applicationStatus == 'applied' &&
      !['conflict', 'rejected'].contains(e.deliveryStatus);
  static Map<String, Object?> _json(String text) =>
      Map<String, Object?>.from(jsonDecode(text) as Map);
}

class _Balance {
  BigInt available = BigInt.zero, pending = BigInt.zero, blocked = BigInt.zero;
  void add(String state, BigInt points) {
    switch (state) {
      case 'available':
        available += points;
      case 'credit_pending':
        pending += points;
      case 'card_conflict' || 'program_conflict':
        blocked += points;
    }
  }

  LoyaltyBalance get value =>
      LoyaltyBalance(available: available, pending: pending, blocked: blocked);
}

class _Purchases {
  int count = 0;
  BigInt net = BigInt.zero;
  DateTime? last;
  void add(BigInt amount, DateTime at) {
    count++;
    net += amount;
    if (last == null || at.isAfter(last!)) last = at;
  }
}

/// Vista del executor reservado, sin otra instancia de GeneratedDatabase.
class _ReadContext extends DatabaseConnectionUser {
  _ReadContext(this.attachedDatabase, QueryExecutor executor)
    : super.delegate(attachedDatabase, executor: executor);
  @override
  final AppDatabase attachedDatabase;
}

/// Revisión e identidad ya existentes; no crea tablas/triggers ni escribe filas.
/// Los triggers v21 cubren todos los orígenes del resumen, incluido checkpoint.
Future<String?> readLoyaltyOverviewSourceStamp(
  DatabaseConnectionUser db,
) async {
  final row = await db
      .customSelect(
        'SELECT data_revision, server_instance_id, generation_id, dataset_id '
        'FROM recovery_local_state WHERE singleton = 1',
      )
      .getSingleOrNull();
  return row == null ? null : jsonEncode(row.data);
}
