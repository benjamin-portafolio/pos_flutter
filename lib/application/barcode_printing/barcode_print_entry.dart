/// Read-only snapshot of one current active variant. Codes remain textual.
class BarcodePrintEntry {
  const BarcodePrintEntry({
    required this.variantId,
    required this.articleName,
    this.variantName,
    required this.code,
    this.categoryId,
    this.categoryName,
    required this.accredited,
    this.generatedAtMs,
  });
  final String variantId;
  final String articleName;
  final String? variantName;
  final String code;
  final String? categoryId;
  final String? categoryName;
  final bool accredited;
  final int? generatedAtMs;
  String get name {
    String clean(String value) => value.trim().replaceAll(RegExp(r'\s+'), ' ');
    final article = clean(articleName);
    final variant = clean(variantName ?? '');
    return variant.isEmpty || variant.toLowerCase() == article.toLowerCase()
        ? article
        : '$article - $variant';
  }

  String get category => categoryName ?? 'Sin categoría';
}
