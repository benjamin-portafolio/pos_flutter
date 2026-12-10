import 'package:drift/drift.dart';
import 'common_fields.dart';
import 'customer_card_batches.dart';

/// Tarjetas emitidas; el titular vive en customer_card_assignments.
/// CommonFields conserva la procedencia del evento de emisión.
@DataClassName('CustomerCardRow')
class CustomerCards extends Table with CommonFields {
  /// Lote propietario, no se elimina para liberar códigos.
  TextColumn get batchId => text().references(
    CustomerCardBatches,
    #id,
    onDelete: KeyAction.restrict,
  )();

  /// Código canónico de tarjetas; espacio independiente de productos.
  TextColumn get code => text().unique()();

  /// Posición estable de impresión, base cero.
  IntColumn get position => integer()();
  @override
  Set<Column> get primaryKey => {id};
  @override
  List<String> get customConstraints => [
    "CHECK (length(code) IN (14,26) AND substr(code,1,2) = 'TC' AND substr(code,3) NOT GLOB '*[^0-9]*')",
    'CHECK (position BETWEEN 0 AND 199)',
    'UNIQUE (batch_id, position)',
    'CHECK (version = 1)',
  ];
}
