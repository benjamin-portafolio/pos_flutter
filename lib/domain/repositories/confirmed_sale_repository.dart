import '../ventas/confirmed_sale.dart';

abstract interface class ConfirmedSaleRepository {
  Stream<List<ConfirmedSale>> watchSales();
}

/// Local period reads include originals of adjustments dated in the period,
/// with their complete adjustment history, even for older sales.
abstract interface class ConfirmedSalePeriodReads {
  Stream<List<ConfirmedSale>> watchSalesInPeriod(
    DateTime start,
    DateTime endExclusive,
  );
}

extension ConfirmedSaleRepositoryPeriod on ConfirmedSaleRepository {
  Stream<List<ConfirmedSale>> watchSalesInPeriod(
    DateTime start,
    DateTime endExclusive,
  ) => this is ConfirmedSalePeriodReads
      ? (this as ConfirmedSalePeriodReads).watchSalesInPeriod(
          start,
          endExclusive,
        )
      : watchSales();
}
