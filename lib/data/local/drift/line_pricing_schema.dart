import 'package:sqlite3/sqlite3.dart';

String _uuid(String x) =>
    """(typeof($x)='text' AND length($x)=36
 AND substr($x,9,1)='-' AND substr($x,14,1)='-' AND substr($x,19,1)='-' AND substr($x,24,1)='-'
 AND substr($x,15,1)='4' AND lower(substr($x,20,1)) IN ('8','9','a','b')
 AND length(replace($x,'-',''))=32 AND lower(replace($x,'-','')) NOT GLOB '*[^0-9a-f]*')""";
String _utf16(String x) =>
    """(WITH RECURSIVE chars(n) AS (SELECT 1 UNION ALL SELECT n+1 FROM chars WHERE n<length($x))
 SELECT sum(CASE WHEN unicode(substr($x,n,1))>65535 THEN 2 ELSE 1 END) FROM chars)""";
final _m = 'NEW.manual_price_metadata_json';
String _get(String key) => "json_extract($_m,'\$.$key')";
String _type(String key) => "json_type($_m,'\$.$key')";
final _manualValid =
    """CASE WHEN $_m IS NULL THEN 0 WHEN json_valid($_m) THEN
 json_type($_m)='object' AND (SELECT count(*) FROM json_each($_m))=5
 AND ${_uuid(_get('operation_id'))}
 AND ${_type('user_id')}='text' AND length(${_get('user_id')})>0 AND trim(${_get('user_id')})=${_get('user_id')} AND ${_utf16(_get('user_id'))}<=500
 AND ${_type('device_id')}='text' AND length(${_get('device_id')})>0 AND trim(${_get('device_id')})=${_get('device_id')} AND ${_utf16(_get('device_id'))}<=500
 AND ${_type('changed_at_ms')}='integer' AND ${_get('changed_at_ms')} BETWEEN 1 AND 9007199254740991
 AND (${_type('reason')}='null' OR (${_type('reason')}='text' AND length(${_get('reason')})>0 AND trim(${_get('reason')})=${_get('reason')} AND ${_utf16(_get('reason'))}<=200)) ELSE 0 END""";
final _lineValid =
    """
(NEW.price_snapshot_version IS NULL AND NEW.normal_price_minor_snapshot IS NULL
 AND NEW.offer_price_minor_snapshot IS NULL AND NEW.effective_price_source IS NULL
 AND NEW.price_selection IS NULL AND NEW.price_configuration_event_id IS NULL
 AND NEW.manual_price_metadata_json IS NULL)
OR (typeof(NEW.price_snapshot_version)='integer' AND NEW.price_snapshot_version IN (2,3)
 AND typeof(NEW.normal_price_minor_snapshot)='integer' AND NEW.normal_price_minor_snapshot BETWEEN 1 AND 9007199254740991
 AND (NEW.offer_price_minor_snapshot IS NULL OR (typeof(NEW.offer_price_minor_snapshot)='integer' AND NEW.offer_price_minor_snapshot BETWEEN 1 AND NEW.normal_price_minor_snapshot))
 AND (NEW.consumption_configuration_key_present=1 OR NEW.consumption_configuration_key IS NULL)
 AND ${_uuid('NEW.price_configuration_event_id')}
 AND ((NEW.price_snapshot_version=2 AND NEW.price_selection='inherit' AND NEW.manual_price_metadata_json IS NULL)
   OR (NEW.price_snapshot_version=3 AND NEW.price_selection IN ('inherit','normal','offer','manual')))
 AND ((NEW.price_selection='manual' AND NEW.effective_price_source='manual' AND ($_manualValid))
 OR (NEW.price_selection!='manual' AND NEW.manual_price_metadata_json IS NULL
 AND (NEW.price_selection='inherit' OR NEW.effective_price_source=NEW.price_selection)
 AND ((NEW.effective_price_source='normal' AND NEW.unit_price_minor=NEW.normal_price_minor_snapshot)
 OR (NEW.effective_price_source='offer' AND NEW.offer_price_minor_snapshot IS NOT NULL AND NEW.unit_price_minor=NEW.offer_price_minor_snapshot)))))
""";
const _saleValid = """
(NEW.pricing_contract_version IS NULL AND NEW.pricing_mode IS NULL)
OR (NEW.pricing_contract_version IS NULL AND NEW.status='borrador' AND NEW.pricing_mode='normal')
OR (NEW.pricing_contract_version IN (2,3) AND NEW.pricing_mode IN ('normal','offer'))
""";
final linePricingTriggers = <String>[
  for (final operation in ['INSERT', 'UPDATE'])
    for (final table in ['sale_items', 'sales'])
      'CREATE TRIGGER line_v3_${table}_${operation.toLowerCase()} BEFORE $operation ON $table '
          'WHEN NOT COALESCE((${table == 'sale_items' ? _lineValid : _saleValid}) '
          "AND ${table == 'sale_items' ? '(NEW.price_snapshot_version IS NULL OR NEW.price_snapshot_version != 3 OR EXISTS (SELECT 1 FROM sales WHERE id=NEW.sale_id AND pricing_contract_version=3))' : (operation == 'UPDATE' ? '(OLD.pricing_contract_version IS NULL OR OLD.pricing_contract_version!=3 OR NEW.pricing_contract_version=3)' : '1')},0) "
          "BEGIN SELECT RAISE(ABORT,'Contrato de precio incoherente'); END",
];

/// Rebuild only sales (inline CHECK); preserve incoming FKs and all other data.
/// Caller has verified the full v20 fingerprint, disabled FKs and begun a transaction.
void addLinePricingSchema(Database db) {
  final sql =
      db
              .select(
                "SELECT sql FROM sqlite_master WHERE type='table' AND name='sales'",
              )
              .single['sql']
          as String;
  const oldCheck =
      'pricing_contract_version IS NULL OR pricing_contract_version = 2';
  if (!sql.contains(oldCheck)) {
    throw StateError('CHECK de cabecera desconocido.');
  }
  final objects = db
      .select(
        "SELECT sql FROM sqlite_master WHERE tbl_name='sales' AND type IN ('index','trigger') AND sql IS NOT NULL AND name NOT LIKE 'offer_v2_%'",
      )
      .map((r) => r['sql'] as String)
      .toList();
  for (final table in ['sales', 'sale_items']) {
    for (final op in ['insert', 'update']) {
      db.execute('DROP TRIGGER offer_v2_${table}_$op');
    }
  }
  final replacement = sql
      .replaceFirst(
        RegExp(r'CREATE TABLE "?sales"?'),
        'CREATE TABLE "sales_line_v3"',
      )
      .replaceFirst(
        oldCheck,
        'pricing_contract_version IS NULL OR pricing_contract_version IN (2,3)',
      );
  db.execute(replacement);
  db.execute('INSERT INTO sales_line_v3 SELECT * FROM sales');
  db.execute('DROP TABLE sales');
  db.execute('ALTER TABLE sales_line_v3 RENAME TO sales');
  for (final ddl in objects) {
    db.execute(ddl);
  }
  db.execute(
    'ALTER TABLE sale_items ADD COLUMN "manual_price_metadata_json" TEXT NULL',
  );
  db.execute(
    'ALTER TABLE sale_items ADD COLUMN "consumption_configuration_key_present" INTEGER NOT NULL DEFAULT 1 CHECK ("consumption_configuration_key_present" IN (0, 1))',
  );
  for (final ddl in linePricingTriggers) {
    db.execute(ddl);
  }
}
