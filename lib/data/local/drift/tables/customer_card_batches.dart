import 'package:drift/drift.dart';
import 'common_fields.dart';

/// Emisión inmutable. CommonFields vincula cada lote con su único evento.
@DataClassName('CustomerCardBatchRow')
class CustomerCardBatches extends Table with CommonFields {
  /// Identidad persistente del intento; coincide con id.
  TextColumn get intentId => text().unique()();

  /// Comercio, papel, textos y versión del diseño congelados.
  TextColumn get snapshotJson => text()();

  /// Fecha UTC del intento en milisegundos.
  IntColumn get occurredAtMs => integer()();

  /// Instalación emisora; no implica impresión física.
  TextColumn get deviceId => text()();

  /// Recuento inmutable, 1–200.
  IntColumn get cardCount => integer()();
  @override
  Set<Column> get primaryKey => {id};
  @override
  List<String> get customConstraints => [
    'CHECK (id = intent_id)',
    'CHECK (card_count BETWEEN 1 AND 200)',
    'CHECK (version = 1)',
  ];
}
