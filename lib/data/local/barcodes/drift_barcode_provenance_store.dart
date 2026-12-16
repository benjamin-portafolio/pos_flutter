import '../../../domain/articulos/codigo_barras.dart';
import 'package:drift/drift.dart';
import '../../../application/barcodes/barcode_provenance_store.dart';
import '../../../domain/articulos/barcode_source.dart';
import '../drift/app_database.dart';

class DriftBarcodeProvenanceStore implements BarcodeProvenanceStore {
  DriftBarcodeProvenanceStore(this.db, {this.requireReassignment});
  final Future<void> Function()? requireReassignment;
  final AppDatabase db;
  @override
  Future<int?> generatedAtMs(String? code) async {
    if (code == null) return null;
    final row = await db
        .customSelect(
          'SELECT generated_at_ms FROM barcode_local_issues WHERE barcode=?',
          variables: [Variable(code)],
        )
        .getSingleOrNull();
    return row?.readNullable<int>('generated_at_ms');
  }

  @override
  Future<String?> resolve(
    String? code,
    String? requested, {
    String? previousCode,
    String? previousSource,
  }) async {
    code = CodigoBarras.fromInput(code).value;
    if (code == null) return null;
    if (code != previousCode && requireReassignment != null) {
      final owners = await db
          .customSelect(
            'SELECT v.active AND p.active AS available FROM product_variants v JOIN products p ON p.id=v.product_id WHERE v.barcode=?',
            variables: [Variable(code)],
          )
          .get();
      if (owners.isNotEmpty &&
          owners.every((r) => r.read<int>('available') == 0)) {
        await requireReassignment!();
      }
    }
    final issue = await db
        .customSelect(
          'SELECT 1 FROM barcode_local_issues WHERE barcode=?',
          variables: [Variable(code)],
        )
        .get();
    if (issue.isNotEmpty) return 'generated';
    if (code == previousCode && previousSource == 'generated') {
      throw StateError('Falta registro de emisión del código.');
    }
    if (code == previousCode && previousSource != null) return previousSource;
    if (requested == 'generated') {
      throw StateError('La emisión de este código no está acreditada.');
    }
    if (isReservedBarcode(code)) {
      final claim = await db
          .customSelect(
            'SELECT 1 FROM barcode_local_claims WHERE barcode=?',
            variables: [Variable(code)],
          )
          .get();
      if (claim.isEmpty) {
        throw StateError(
          'Espacio interno reservado: genera el código desde el POS.',
        );
      }
    }
    return normalizeBarcodeSource(code, requested ?? 'manual');
  }
}
