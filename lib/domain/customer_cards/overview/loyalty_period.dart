import 'loyalty_period_window.dart';

/// Días calendario de la zona local del POS; el reloj se inyecta en el lector.
class LoyaltyPeriod {
  const LoyaltyPeriod.thisMonth()
    : _kind = _PeriodKind.thisMonth,
      firstDay = null,
      lastDay = null;
  const LoyaltyPeriod.today()
    : _kind = _PeriodKind.today,
      firstDay = null,
      lastDay = null;
  const LoyaltyPeriod.last30Days()
    : _kind = _PeriodKind.last30Days,
      firstDay = null,
      lastDay = null;
  LoyaltyPeriod.custom({required DateTime firstDay, required DateTime lastDay})
    : _kind = _PeriodKind.custom,
      firstDay = _day(firstDay.toLocal()),
      lastDay = _day(lastDay.toLocal()) {
    if (this.lastDay!.isBefore(this.firstDay!)) {
      throw ArgumentError('El final precede al inicio del periodo.');
    }
  }
  final _PeriodKind _kind;
  final DateTime? firstDay, lastDay;
  static DateTime _day(DateTime d) => DateTime(d.year, d.month, d.day);
  LoyaltyPeriodWindow resolve(DateTime reference) {
    final now = reference.toLocal();
    final today = _day(now);
    // Constructores de calendario, no duraciones de 24 h: respeta cambios de zona.
    final start = switch (_kind) {
      _PeriodKind.thisMonth => DateTime(now.year, now.month),
      _PeriodKind.today => today,
      _PeriodKind.last30Days => DateTime(now.year, now.month, now.day - 29),
      _PeriodKind.custom => firstDay!,
    };
    final last = lastDay ?? today;
    return LoyaltyPeriodWindow(
      start: start,
      endExclusive: DateTime(last.year, last.month, last.day + 1),
      asOf: now,
    );
  }
}

enum _PeriodKind { thisMonth, today, last30Days, custom }
