import '../../../application/barcode_printing/barcode_print_catalog.dart';
import '../../../application/barcode_printing/barcode_print_entry.dart';
import '../drift/app_database.dart';

class DriftBarcodePrintCatalog implements BarcodePrintCatalog {
  DriftBarcodePrintCatalog(this.db);
  final AppDatabase db;
  @override
  Future<List<BarcodePrintEntry>> read() => db.transaction(() async {
    final rows = await db.customSelect('''
SELECT v.id, p.name AS article_name, v.name AS variant_name, v.barcode,
p.category_id, c.name AS category_name, i.generated_at_ms,
CASE WHEN v.barcode_source='generated' AND i.barcode IS NOT NULL
 AND i.first_variant_id=v.id THEN 1 ELSE 0 END AS accredited
FROM product_variants v JOIN products p ON p.id=v.product_id
LEFT JOIN categories c ON c.id=p.category_id
LEFT JOIN barcode_local_issues i ON i.barcode=v.barcode
WHERE p.active=1 AND v.active=1 AND v.barcode IS NOT NULL
ORDER BY p.name,v.name,v.id
''').get();
    return [
      for (final r in rows)
        BarcodePrintEntry(
          variantId: r.read<String>('id'),
          articleName: r.read<String>('article_name'),
          variantName: r.readNullable<String>('variant_name'),
          code: r.read<String>('barcode'),
          categoryId: r.readNullable<String>('category_id'),
          categoryName: r.readNullable<String>('category_name'),
          generatedAtMs: r.readNullable<int>('generated_at_ms'),
          accredited: r.read<int>('accredited') == 1,
        ),
    ];
  });
}
