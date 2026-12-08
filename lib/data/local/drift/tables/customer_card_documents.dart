import 'package:drift/drift.dart';
import 'events.dart';

/// Artefactos técnicos locales inmutables. No CommonFields: no son proyecciones
/// ni eventos remotos. El BLOB permite respaldar los bytes originales con SQLite.
@DataClassName('CustomerCardDocumentRow')
class CustomerCardDocuments extends Table {
  /// Identidad de esta exportación y referencia de caché `exportId.pdf`.
  TextColumn get exportId => text()();

  /// Identidad de emisión, también si su proyección pierde un conflicto.
  /// Sin FK: conserva el PDF rechazado junto al evento auditado, sin bloquear al ganador.
  TextColumn get batchId => text()();

  /// Evento de emisión acreditado por estos bytes, evita mezclar un ganador distinto.
  TextColumn get eventId =>
      text().references(Events, #eventId, onDelete: KeyAction.restrict)();

  /// PDF persistido antes de publicar cualquier salida.
  BlobColumn get bytes => blob()();

  /// SHA-256 de bytes, comprobado antes de cualquier salida.
  TextColumn get sha256 => text()();

  /// Momento de publicación local de esta exportación.
  IntColumn get createdAtMs => integer()();

  /// Solo el documento inicial del dispositivo emisor es original.
  BoolColumn get isOriginal => boolean()();
  @override
  Set<Column> get primaryKey => {exportId};
}
