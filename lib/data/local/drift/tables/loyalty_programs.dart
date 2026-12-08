import 'package:drift/drift.dart';
import 'common_fields.dart';

/// Singleton del programa; CommonFields conserva versión y eventos de su historia.
@DataClassName('LoyaltyProgramRow')
class LoyaltyPrograms extends Table with CommonFields {
  /// Snapshot canónico del programa; NULL significa sin configurar.
  TextColumn get programJson => text().nullable()();
  @override
  Set<Column> get primaryKey => {id};
  @override
  List<String> get customConstraints => [
    "CHECK (id = '00000000-0000-4000-8000-000000000001')",
    'CHECK (version >= 1)',
  ];
}
