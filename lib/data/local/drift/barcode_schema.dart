/// Allocation metadata is not an event projection: no CommonFields, versions or
/// event references. Claims outlive variants; block ownership is installation based.
const barcodeTables = <String>[
  // installation_id identifies the physical installation+fence epoch; namespace
  // is its 12 decimal digits; next_value is the next monotonic standalone integer.
  'CREATE TABLE barcode_local_allocator (installation_id TEXT PRIMARY KEY, namespace TEXT NOT NULL, next_value INTEGER NOT NULL CHECK(next_value BETWEEN 1 AND 10000000000000000))',
  // block_id is the server reservation UUID; installation_id is its owner;
  // format_version distinguishes legacy 32 digits (1) from compact 12 (2).
  // range_start/range_end are inclusive; next_value==range_end+1 is exhausted.
  'CREATE TABLE barcode_local_blocks (block_id TEXT PRIMARY KEY, installation_id TEXT NOT NULL, range_start INTEGER NOT NULL, range_end INTEGER NOT NULL, next_value INTEGER NOT NULL, format_version INTEGER NOT NULL DEFAULT 1 CHECK(format_version IN(1,2) AND (format_version=1 OR range_end<=99999999)), CHECK(range_start >= 1 AND range_end BETWEEN range_start AND 9999999999999999 AND next_value BETWEEN range_start AND range_end+1))',
  // barcode is the immutable textual identity; installation_id identifies the
  // issuer (synced for authoritative recovery); block_id is optional offline
  // reservation; generated_at_ms is effective issuance UTC milliseconds (null
  // for unproven history), never block reservation or assignment time. first_variant_id records its first assignment, never released.
  'CREATE TABLE barcode_local_issues (barcode TEXT PRIMARY KEY, installation_id TEXT NOT NULL, block_id TEXT NULL REFERENCES barcode_local_blocks(block_id) ON DELETE RESTRICT, first_variant_id TEXT NULL, generated_at_ms INTEGER NULL CHECK(generated_at_ms IS NULL OR generated_at_ms BETWEEN 1 AND 9007199254740991))',
  // barcode + variant_id retain each historical owner, including inactive and
  // replaced variants. No FK: deleting a projection never frees this identity.
  'CREATE TABLE barcode_local_claims (barcode TEXT NOT NULL, variant_id TEXT NOT NULL, PRIMARY KEY(barcode,variant_id))',
  // request_id is a retry-stable UUID owned by installation_id. kind is single
  // or block; response_json retains the confirmed wire response, completed marks
  // a resolved/retired intent. format_version preserves retry intent across upgrades. Both fields survive process restart.
  "CREATE TABLE barcode_requests (request_id TEXT PRIMARY KEY, installation_id TEXT NOT NULL, kind TEXT NOT NULL CHECK(kind IN ('single','block')), response_json TEXT NULL, completed INTEGER NOT NULL DEFAULT 0 CHECK(completed IN (0,1)), format_version INTEGER NOT NULL DEFAULT 1 CHECK(format_version IN(1,2)))",
];
const barcodeSourceColumn =
    'ALTER TABLE product_variants ADD COLUMN barcode_source TEXT NULL';
final barcodeTriggers = <String>[
  '''CREATE TRIGGER barcode_block_exclusive BEFORE INSERT ON barcode_local_blocks WHEN EXISTS(SELECT 1 FROM barcode_local_blocks WHERE block_id<>NEW.block_id AND range_start<=NEW.range_end AND range_end>=NEW.range_start) BEGIN SELECT RAISE(ABORT,'Bloques superpuestos'); END''',

  for (final op in ['INSERT', 'UPDATE'])
    '''CREATE TRIGGER barcode_source_${op.toLowerCase()} BEFORE $op ON product_variants
    WHEN NOT ((NEW.barcode IS NULL AND NEW.barcode_source IS NULL) OR
      (NEW.barcode IS NOT NULL AND NEW.barcode_source IS NOT NULL AND NEW.barcode_source IN ('generated','scanned','manual','unknown')))
    BEGIN SELECT RAISE(ABORT, 'Procedencia de código inválida'); END''',
  for (final op in ['INSERT', 'UPDATE'])
    '''CREATE TRIGGER barcode_claim_${op.toLowerCase()} BEFORE $op ON product_variants WHEN NEW.barcode IS NOT NULL
    BEGIN
      SELECT CASE WHEN NOT EXISTS(SELECT 1 FROM barcode_local_claims WHERE barcode=NEW.barcode AND variant_id=NEW.id)
        AND EXISTS(SELECT 1 FROM barcode_local_claims WHERE barcode=NEW.barcode)
        THEN RAISE(ABORT, 'Código ocupado o retirado') END;
      SELECT CASE WHEN NEW.barcode_source='generated' AND NOT EXISTS(SELECT 1 FROM barcode_local_issues WHERE barcode=NEW.barcode AND (first_variant_id IS NULL OR first_variant_id=NEW.id))
        THEN RAISE(ABORT, 'Emisión no acreditada') END;
      SELECT CASE WHEN ((length(NEW.barcode)=32 AND (NEW.barcode GLOB '2900*' OR NEW.barcode GLOB '2901*')) OR (length(NEW.barcode)=12 AND NEW.barcode GLOB '2900*') OR (length(NEW.barcode)=18 AND NEW.barcode GLOB '29*'))
        AND coalesce(NEW.barcode_source,'unknown')<>'generated' AND NOT EXISTS(SELECT 1 FROM barcode_local_claims WHERE barcode=NEW.barcode AND variant_id=NEW.id)
        THEN RAISE(ABORT, 'Espacio interno reservado') END;
      SELECT CASE WHEN NEW.barcode_source<>'generated' AND EXISTS(SELECT 1 FROM barcode_local_issues WHERE barcode=NEW.barcode) THEN RAISE(ABORT,'Conserve origen generado') END;
      INSERT INTO barcode_local_claims SELECT NEW.barcode,NEW.id WHERE NOT EXISTS(SELECT 1 FROM barcode_local_claims WHERE barcode=NEW.barcode AND variant_id=NEW.id);
      UPDATE barcode_local_issues SET first_variant_id=NEW.id WHERE barcode=NEW.barcode AND first_variant_id IS NULL;
    END''',
];

/// Seed occupancy from typed-era product history as well as the current projection.
/// BEFORE and AFTER preserve removed/replaced labels; events themselves are untouched.
const barcodeHistoryClaims = """
INSERT OR IGNORE INTO barcode_local_claims(barcode,variant_id)
SELECT json_extract(v.value,'\$.barcode'),json_extract(v.value,'\$.variant_id')
FROM events e, json_each(json_array(
  json_extract(e.payload,'\$.variants'),json_extract(e.payload,'\$.before.variants'),json_extract(e.payload,'\$.after.variants')
)) states, json_each(states.value) v
WHERE e.event_type IN ('producto_creado','producto_actualizado')
AND json_type(v.value,'\$.barcode')='text'
AND length(json_extract(v.value,'\$.barcode')) BETWEEN 1 AND 32
AND json_extract(v.value,'\$.barcode') NOT GLOB '*[^0-9]*'
AND json_type(v.value,'\$.variant_id')='text'
""";

/// Additive v13→v14: no inferred historical dates.
const barcodeDateColumn =
    'generated_at_ms INTEGER NULL CHECK(generated_at_ms IS NULL OR generated_at_ms BETWEEN 1 AND 9007199254740991)';
const barcodeVariantDateColumn =
    'barcode_generated_at_ms INTEGER NULL CHECK(barcode_generated_at_ms IS NULL OR barcode_generated_at_ms BETWEEN 1 AND 9007199254740991)';

/// v14→v15 technical receipt metadata. Old blocks/requests keep version 1.
const barcodeBlockFormatColumn =
    'format_version INTEGER NOT NULL DEFAULT 1 CHECK(format_version IN(1,2) AND (format_version=1 OR range_end<=99999999))';
const barcodeRequestFormatColumn =
    'format_version INTEGER NOT NULL DEFAULT 1 CHECK(format_version IN(1,2))';
