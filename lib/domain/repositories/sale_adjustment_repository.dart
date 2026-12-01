import '../ventas/adjusted_sale.dart';

abstract interface class SaleAdjustmentRepository {
  Stream<List<AdjustedSale>> watchSales();
}

/// Local period reads include originals of adjustments dated in the period,
/// with their complete adjustment history, even for older sales.
abstract interface class SaleAdjustmentPeriodReads {
  Stream<List<AdjustedSale>> watchSalesInPeriod(
    DateTime start,
    DateTime endExclusive,
  );
}

extension SaleAdjustmentRepositoryPeriod on SaleAdjustmentRepository {
  Stream<List<AdjustedSale>> watchSalesInPeriod(
    DateTime start,
    DateTime endExclusive,
  ) => this is SaleAdjustmentPeriodReads
      ? (this as SaleAdjustmentPeriodReads).watchSalesInPeriod(
          start,
          endExclusive,
        )
      : watchSales();
}
