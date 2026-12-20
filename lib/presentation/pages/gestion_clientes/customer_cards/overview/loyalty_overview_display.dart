import '../../../../../domain/customer_cards/loyalty_calculator.dart';
import '../../../../../domain/customer_cards/overview/loyalty_points_average.dart';

/// Formato de presentación: ninguna magnitud agregada pasa por double.
class LoyaltyOverviewDisplay {
  static String average(LoyaltyPointsAverage value) {
    final denominator =
        value.denominatorPurchases * LoyaltyCalculator.atomsPerPoint;
    final scaled = value.numeratorAtoms.abs() * BigInt.from(100);
    final rounded =
        (scaled * BigInt.two + denominator) ~/ (denominator * BigInt.two);
    return '${value.numeratorAtoms.isNegative ? '-' : ''}'
        '${rounded ~/ BigInt.from(100)}.'
        '${(rounded % BigInt.from(100)).toString().padLeft(2, '0')}';
  }

  static String date(DateTime value) {
    final d = value.toLocal();
    return '${d.day.toString().padLeft(2, '0')}/'
        '${d.month.toString().padLeft(2, '0')}/${d.year}';
  }

  static String dateTime(DateTime value) {
    final d = value.toLocal();
    return '${date(d)} ${d.hour.toString().padLeft(2, '0')}:'
        '${d.minute.toString().padLeft(2, '0')}';
  }
}
