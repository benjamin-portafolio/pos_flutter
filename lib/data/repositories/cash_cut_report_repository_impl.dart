import 'package:drift/drift.dart';
import '../../domain/caja/cash_cut_report.dart';
import '../../domain/caja/cash_session.dart';
import '../../domain/repositories/cash_cut_report_repository.dart';
import '../../domain/repositories/confirmed_sale_repository.dart';
import '../../domain/ventas/confirmed_sale.dart';
import '../../application/sync/payloads/venta_confirmada_payload.dart';
import '../local/drift/app_database.dart';

class CashCutReportRepositoryImpl implements CashCutReportRepository {
  CashCutReportRepositoryImpl(this.db, this.sales);
  final AppDatabase db;
  final ConfirmedSaleRepository sales;

  @override
  Future<CashCutReport> load(CashSession session) async {
    if (!session.isClosed || session.closedMovements == null) {
      throw StateError('El corte debe estar cerrado y conservar su evidencia.');
    }
    final start = DateTime.fromMillisecondsSinceEpoch(session.openedAtMs);
    final end = DateTime.fromMillisecondsSinceEpoch(session.closedAtMs!);
    final closingEvent = await db.eventDao.obtenerEventoPorId(
      session.lastEventId,
    );
    if (closingEvent == null) throw StateError('Falta el evento de cierre.');
    final cutoffSequence = closingEvent.localSequence;
    final openingEvent = await db.eventDao.obtenerEventoPorId(
      session.openingEventId,
    );
    if (openingEvent == null) throw StateError('Falta el evento de apertura.');
    final devices = session.shared?.members.keys.toSet() ?? {session.deviceId};
    final movements = session.closedMovements!;
    final boundSaleIds = movements
        .where((m) => m.sourceType == 'sale_payment')
        .map((m) => m.saleId)
        .whereType<String>()
        .toSet();
    if (movements.any(
      (m) => m.sourceType == 'sale_payment' && m.saleId == null,
    )) {
      throw StateError('Falta la venta de un cobro incluido en el corte.');
    }
    final origins =
        await (db.select(db.events)..where(
              (e) =>
                  e.eventType.equals(VentaConfirmadaPayload.eventType) &
                  e.applicationStatus.equals('applied') &
                  e.localSequence.isBiggerOrEqualValue(
                    openingEvent.localSequence,
                  ) &
                  e.localSequence.isSmallerOrEqualValue(cutoffSequence) &
                  e.deviceId.isIn(devices) &
                  e.createdAtLocal.isBiggerOrEqualValue(start) &
                  e.createdAtLocal.isSmallerOrEqualValue(end),
            ))
            .get();
    final periodIds = origins.map((e) => e.aggregateId).toSet();
    final all = await sales
        .watchSalesInPeriod(start, end.add(const Duration(milliseconds: 1)))
        .first;
    final adjustmentIds = all
        .expand((s) => s.adjustments)
        .map((a) => a.eventId)
        .toSet()
        .toList();
    final knownEvents = <String>{};
    for (var i = 0; i < adjustmentIds.length; i += 400) {
      final rows =
          await (db.selectOnly(db.events)
                ..addColumns([db.events.eventId])
                ..where(
                  db.events.eventId.isIn(adjustmentIds.skip(i).take(400)) &
                      db.events.localSequence.isSmallerOrEqualValue(
                        cutoffSequence,
                      ),
                ))
              .get();
      knownEvents.addAll(rows.map((r) => r.read(db.events.eventId)!));
    }
    final selected = <ConfirmedSale>[];
    for (final sale in all) {
      // Cash is attributed by the close evidence, never merely by its date.
      if (!(sale.paymentMethod == 'cash'
          ? boundSaleIds.contains(sale.id) ||
                (sale.cashAmountMinor == 0 && periodIds.contains(sale.id))
          : periodIds.contains(sale.id))) {
        continue;
      }
      final adjustments = sale.adjustments
          .where(
            (a) =>
                knownEvents.contains(a.eventId) &&
                !a.occurredAt.isAfter(end) &&
                !['conflict', 'rejected'].contains(a.deliveryStatus),
          )
          .toList();
      selected.add(
        ConfirmedSale(
          id: sale.id,
          paymentMethod: sale.paymentMethod,
          cashRoundingMinor: sale.cashRoundingMinor,
          cardPayment: sale.cardPayment,
          createdAt: sale.createdAt,
          totalMinor: sale.totalMinor,
          receivedMinor: sale.receivedMinor,
          changeMinor: sale.changeMinor,
          currency: sale.currency,
          deliveryStatus: sale.deliveryStatus,
          reason: sale.reason,
          items: sale.items,
          adjustments: adjustments,
        ),
      );
    }
    if (!boundSaleIds.every((id) => selected.any((s) => s.id == id))) {
      throw StateError(
        'No se encontró el detalle de todas las ventas del corte.',
      );
    }
    final descriptions = <String, String>{};
    final transferExpenses = <({String description, int amountMinor})>[];
    final entryIds = movements
        .where((m) => m.sourceType == 'financial_entry')
        .map((m) => m.sourceId)
        .toList();
    for (var i = 0; i < entryIds.length; i += 400) {
      final chunk = entryIds.skip(i).take(400);
      final entries = await (db.select(
        db.financialEntries,
      )..where((t) => t.id.isIn(chunk))).get();
      for (final entry in entries) {
        descriptions[entry.id] = [
          entry.categoryNameSnapshot,
          if (entry.notes != null) entry.notes!,
        ].join(' · ');
      }
    }
    final transfers =
        await (db.select(db.financialEntries).join([
                innerJoin(
                  db.events,
                  db.events.eventId.equalsExp(
                    db.financialEntries.createdEventId,
                  ),
                ),
              ])
              ..where(
                db.financialEntries.method.equals('transfer') &
                    db.financialEntries.direction.equals('out') &
                    db.events.deviceId.isIn(devices) &
                    db.events.localSequence.isSmallerOrEqualValue(
                      cutoffSequence,
                    ) &
                    db.financialEntries.occurredAtMs.isBiggerOrEqualValue(
                      session.openedAtMs,
                    ) &
                    db.financialEntries.occurredAtMs.isSmallerOrEqualValue(
                      session.closedAtMs!,
                    ),
              )
              ..orderBy([
                OrderingTerm.asc(db.financialEntries.occurredAtMs),
                OrderingTerm.asc(db.financialEntries.id),
              ]))
            .get();
    for (final row in transfers) {
      final entry = row.readTable(db.financialEntries);
      final label = [
        entry.categoryNameSnapshot,
        if (entry.notes != null) entry.notes!,
      ].join(' · ');
      transferExpenses.add((
        description: label,
        amountMinor: entry.amountMinor,
      ));
    }
    return CashCutReport(
      session: session,
      sales: selected,
      movementDescriptions: descriptions,
      transferExpenses: transferExpenses,
    );
  }
}
