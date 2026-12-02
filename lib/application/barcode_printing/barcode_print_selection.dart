import 'barcode_print_entry.dart';
import 'barcode_print_filter.dart';

/// Every filter change resets selection to all visible, safe results.
/// Ambiguity is computed against the full active catalog before any filter.
class BarcodePrintSelection {
  BarcodePrintSelection(
    List<BarcodePrintEntry> entries, {
    DateTime Function()? now,
  }) : entries = List.unmodifiable(entries),
       now = now ?? DateTime.now {
    final owners = <String, List<BarcodePrintEntry>>{};
    for (final e in entries) {
      owners.putIfAbsent(e.code, () => []).add(e);
    }
    ambiguous = Map.unmodifiable(
      Map.fromEntries(
        owners.entries.where(
          (e) => e.value.map((v) => v.variantId).toSet().length > 1,
        ),
      ),
    );
    apply(const BarcodePrintFilter());
  }
  final List<BarcodePrintEntry> entries;
  final DateTime Function() now;
  late final Map<String, List<BarcodePrintEntry>> ambiguous;
  List<BarcodePrintEntry> results = [];
  final Set<String> selected = {};
  void apply(BarcodePrintFilter filter) {
    final instant = now();
    results = List.unmodifiable(
      entries.where(
        (e) =>
            e.accredited &&
            !ambiguous.containsKey(e.code) &&
            filter.matches(e, instant),
      ),
    );
    selectAll();
  }

  void selectAll() {
    selected
      ..clear()
      ..addAll(results.map((e) => e.variantId));
  }

  void clear() => selected.clear();
  List<BarcodePrintEntry> get selection =>
      List.unmodifiable(results.where((e) => selected.contains(e.variantId)));
}
