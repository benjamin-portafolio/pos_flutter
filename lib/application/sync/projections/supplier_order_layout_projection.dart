import 'sync_projection.dart';

class SupplierOrderLayoutProjection extends SyncProjection {
  SupplierOrderLayoutProjection({
    required super.id,
    required List<String> variantIds,
    required super.version,
    required super.createdEventId,
    required super.lastEventId,
    required super.lastServerSequence,
    super.active = true,
  }) : variantIds = List.unmodifiable(variantIds);
  final List<String> variantIds;

  /// Las posiciones dormidas se conservan; las variantes nuevas aparecen al final.
  List<T> order<T>(List<T> rows, String Function(T) id) {
    final ranks = {
      for (var i = 0; i < variantIds.length; i++) variantIds[i]: i,
    };
    final original = {for (var i = 0; i < rows.length; i++) id(rows[i]): i};
    return [...rows]..sort(
      (a, b) => (ranks[id(a)] ?? variantIds.length + original[id(a)]!)
          .compareTo(ranks[id(b)] ?? variantIds.length + original[id(b)]!),
    );
  }
}
