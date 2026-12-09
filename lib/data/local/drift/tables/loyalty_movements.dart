import 'package:drift/drift.dart';
import 'common_fields.dart';
import 'sales.dart';
import 'clientes.dart';

/// Reconstructible points ledger. id/created_event_id identify the sale or
/// return event. Pending/blocked availability derives from credit and evidence.
@TableIndex.sql(
  'CREATE INDEX ix_loyalty_customer ON loyalty_movements(cliente_id, occurred_at_ms, id)',
)
class LoyaltyMovements extends Table with CommonFields {
  /// Historical sale; a return refers to the same sale.
  TextColumn get saleId => text().references(Sales, #id)();

  /// Frozen customer; never substituted by a conflicting card owner.
  TextColumn get clienteId => text().references(Clientes, #id)();

  /// earn or reverse; reversals retain the original sale's rate.
  TextColumn get kind => text()();

  /// Signed exact integer, scaled by 100,000,000; text avoids integer overflow.
  TextColumn get pointsAtoms => text()();

  /// available, credit_pending, card_conflict or program_conflict.
  TextColumn get state => text()();

  /// True when at least one original line had no known standard cost.
  BoolColumn get partialCost => boolean()();

  /// Business event time in UTC milliseconds.
  IntColumn get occurredAtMs => integer()();
  @override
  Set<Column> get primaryKey => {id};
  @override
  List<String> get customConstraints => [
    "CHECK(kind IN ('earn','reverse'))",
    "CHECK(state IN ('available','credit_pending','card_conflict','program_conflict'))",
    "CHECK(points_atoms = '0' OR (points_atoms NOT GLOB '*[^0-9]*' AND substr(points_atoms,1,1) BETWEEN '1' AND '9') OR (substr(points_atoms,1,1) = '-' AND length(points_atoms)>1 AND substr(points_atoms,2) NOT GLOB '*[^0-9]*' AND substr(points_atoms,2,1) BETWEEN '1' AND '9'))",
    'CHECK(version = 1)',
  ];
}
