import 'package:drift/drift.dart';
import 'package:pos_flutter/application/sync/payloads/sale_item_snapshot.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'line_pricing_harness.dart';

Future<void> seedAmount(LinePricingHarness h, int amount) async {
  await h.catalog();
  await (h.db.update(
    h.db.productVariants,
  )..where((t) => t.id.equals(h.variantId))).write(
    ProductVariantsCompanion(
      salePriceMinor: Value(amount),
      offerPriceMinor: const Value(null),
    ),
  );
  await h.seed(
    snapshot: SaleItemSnapshot.fromJson({
      ...object(linePricingCase('V2-normal')['input']),
      'quantity': 1,
      'unit_price_minor': amount,
      'normal_price_minor_snapshot': amount,
      'offer_price_minor_snapshot': null,
    }),
  );
}
