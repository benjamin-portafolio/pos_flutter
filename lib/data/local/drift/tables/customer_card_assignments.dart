import 'package:drift/drift.dart';
import 'common_fields.dart';
import 'customer_cards.dart';
import 'clientes.dart';

/// One immutable assignment per card; id is the card UUID. Replacements issue
/// a different card, preserving the customer's points and purchase history.
class CustomerCardAssignments extends Table with CommonFields {
  /// Issued card; unique ownership is enforced in both engines.
  TextColumn get cardId => text().unique().references(CustomerCards, #id)();

  /// Customer who accepted the card.
  TextColumn get clienteId => text().references(Clientes, #id)();
  @override
  Set<Column> get primaryKey => {id};
  @override
  List<String> get customConstraints => [
    'CHECK(id = card_id)',
    'CHECK(version = 1)',
  ];
}
