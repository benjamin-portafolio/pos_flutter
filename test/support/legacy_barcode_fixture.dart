import 'package:pos_flutter/data/local/drift/app_database.dart';

/// Test-only pre-migration fixture. New commands must never use this path.
/// Preserves deliberately duplicated historical barcodes for reader regressions.
final _legacyDepth = Expando<int>();
Future<T> seedLegacyBarcodeFixture<T>(
  AppDatabase db,
  Future<T> Function() seed,
) async {
  if ((_legacyDepth[db] ?? 0) > 0) return seed();
  _legacyDepth[db] = 1;
  await db.customSelect('SELECT 1').get();
  final guards = await db
      .customSelect(
        "SELECT sql FROM sqlite_master WHERE type='trigger' AND name LIKE 'barcode_%'",
      )
      .get();
  for (final name in [
    'barcode_block_exclusive',
    'barcode_claim_insert',
    'barcode_claim_update',
    'barcode_source_insert',
    'barcode_source_update',
  ]) {
    await db.customStatement('DROP TRIGGER $name');
  }
  try {
    final result = await seed();
    await db.customStatement(
      "UPDATE product_variants SET barcode_source='unknown' WHERE barcode IS NOT NULL AND barcode_source IS NULL",
    );
    await db.customStatement(
      'INSERT OR IGNORE INTO barcode_local_claims SELECT barcode,id FROM product_variants WHERE barcode IS NOT NULL',
    );
    return result;
  } finally {
    _legacyDepth[db] = 0;
    for (final guard in guards) {
      await db.customStatement(guard.read<String>('sql'));
    }
  }
}
