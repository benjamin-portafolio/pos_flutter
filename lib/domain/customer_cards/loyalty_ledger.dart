import 'loyalty_calculator.dart';

import 'loyalty_line.dart';
import 'loyalty_return.dart';
export 'loyalty_line.dart';
export 'loyalty_return.dart';
export 'loyalty_return_line.dart';

/// Each entry is a sale/return event and an exact signed amount of points.
class LoyaltyLedger {
  static Map<String, BigInt> calculate({
    required String saleEventId,
    required int rateMicros,
    required List<LoyaltyLine> lines,
    required List<LoyaltyReturn> returns,
  }) {
    final eligible = lines.where((l) => l.costMinor != null).toList();
    final margin = eligible.fold(
      BigInt.zero,
      (n, l) => n + BigInt.from(l.totalMinor) - l.costMinor!,
    );
    var previous = LoyaltyCalculator.points(margin, rateMicros);
    final result = <String, BigInt>{saleEventId: previous};
    final returned = <String, int>{}, refunded = <String, int>{};
    for (final r in returns) {
      for (final l in r.lines) {
        if (!lines.any((s) => s.id == l.lineId) ||
            l.quantity < 1 ||
            l.amountMinor < 0) {
          throw StateError('Devolución inválida en puntos.');
        }
        returned.update(
          l.lineId,
          (v) => v + l.quantity,
          ifAbsent: () => l.quantity,
        );
        refunded.update(
          l.lineId,
          (v) => v + l.amountMinor,
          ifAbsent: () => l.amountMinor,
        );
      }
      var remaining = BigInt.zero;
      for (final l in eligible) {
        final quantity = returned[l.id] ?? 0, amount = refunded[l.id] ?? 0;
        if (quantity > l.quantity || amount > l.totalMinor) {
          throw StateError('Devolución excesiva en puntos.');
        }
        remaining +=
            BigInt.from(l.totalMinor - amount) -
            l.costMinor! +
            l.costMinor! * BigInt.from(quantity) ~/ BigInt.from(l.quantity);
      }
      var next = LoyaltyCalculator.points(remaining, rateMicros);
      // Returning a loss-making item never grants extra points.
      if (next > previous) next = previous;
      result[r.eventId] = next - previous;
      previous = next;
    }
    return result;
  }
}
