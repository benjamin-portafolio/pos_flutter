import 'barcode_print_entry.dart';

enum BarcodePrintDate { all, today, range }

/// Calendar constructors calculate each local midnight separately (DST safe).
class BarcodePrintFilter {
  const BarcodePrintFilter({
    this.date = BarcodePrintDate.all,
    this.start,
    this.end,
    this.categories,
    this.query = '',
  });
  final BarcodePrintDate date;
  final DateTime? start;
  final DateTime? end;

  /// null = all, null member = uncategorized. Multiple members are a union.
  final Set<String?>? categories;
  final String query;

  bool matches(BarcodePrintEntry entry, DateTime now) {
    if (categories != null && !categories!.contains(entry.categoryId)) {
      return false;
    }
    final text = query.trim().toLowerCase();
    if (text.isNotEmpty &&
        !'${entry.name} ${entry.code}'.toLowerCase().contains(text)) {
      return false;
    }
    if (date == BarcodePrintDate.all) return true;
    final local = now.toLocal();
    final first = date == BarcodePrintDate.today ? local : start;
    final last = date == BarcodePrintDate.today ? local : end;
    if (first == null || last == null) return false;
    final lower = DateTime(
      first.year,
      first.month,
      first.day,
    ).toUtc().millisecondsSinceEpoch;
    final upper = DateTime(
      last.year,
      last.month,
      last.day + 1,
    ).toUtc().millisecondsSinceEpoch;
    final instant = entry.generatedAtMs;
    return instant != null && instant >= lower && instant < upper;
  }
}
