import 'barcode_schema.dart';

/// v20 keeps every historical claim and the immutable first issuance owner.
/// A new owner is allowed only when a matching variant still exists but no
/// matching variant of an active product is available for sale.
const inactiveBarcodeOwnerSql = '''
EXISTS(SELECT 1 FROM product_variants v JOIN products p ON p.id=v.product_id
  WHERE v.barcode=NEW.barcode AND (v.active=0 OR p.active=0))
AND NOT EXISTS(SELECT 1 FROM product_variants v JOIN products p ON p.id=v.product_id
  WHERE v.barcode=NEW.barcode AND v.id<>NEW.id AND v.active=1 AND p.active=1)
''';

final barcodeReassignmentTriggers = <String>[
  for (final op in ['INSERT', 'UPDATE'])
    barcodeTriggers
        .firstWhere(
          (s) =>
              s.startsWith('CREATE TRIGGER barcode_claim_${op.toLowerCase()} '),
        )
        .replaceFirst(
          '    BEGIN',
          op == 'UPDATE'
              ? """    BEGIN
      SELECT CASE WHEN NEW.active=1 AND (OLD.active=0 OR OLD.barcode IS NOT NEW.barcode)
        AND NEW.last_server_sequence IS OLD.last_server_sequence
        AND EXISTS(SELECT 1 FROM product_variants v JOIN products p ON p.id=v.product_id
          WHERE v.barcode=NEW.barcode AND v.id<>NEW.id AND v.active=1 AND p.active=1)
        THEN RAISE(ABORT, 'El código ya pertenece a otra variante activa') END;"""
              : '    BEGIN',
        )
        .replaceFirst(
          "THEN RAISE(ABORT, 'Código ocupado o retirado') END;",
          "AND NOT ($inactiveBarcodeOwnerSql) THEN RAISE(ABORT, 'Código ocupado o retirado') END;",
        )
        .replaceFirst(
          "THEN RAISE(ABORT, 'Espacio interno reservado') END;",
          "AND NOT ($inactiveBarcodeOwnerSql) THEN RAISE(ABORT, 'Espacio interno reservado') END;",
        )
        .replaceFirst(
          '(first_variant_id IS NULL OR first_variant_id=NEW.id)',
          '''(first_variant_id IS NULL OR first_variant_id=NEW.id
            OR EXISTS(SELECT 1 FROM barcode_local_claims WHERE barcode=NEW.barcode AND variant_id=NEW.id)
            OR ($inactiveBarcodeOwnerSql))''',
        ),
];

const barcodeReassignmentTriggerNames = [
  'barcode_claim_insert',
  'barcode_claim_update',
];
