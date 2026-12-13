import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/data/local/drift/offer_pricing_schema.dart';
import 'package:sqlite3/sqlite3.dart' as sql;
import 'offer_pricing_migration_test.dart' show seedV8, snapshot, hash;

void main() {
  late Directory temp;
  late File file;
  setUp(() async {
    temp = await Directory.systemTemp.createTemp('pos-hot-journal-test-');
    file = File('${temp.path}/pos.sqlite');
    seedV8(file);
  });
  tearDown(() async => temp.delete(recursive: true));

  Future<void> interrupt() async {
    final child = await Process.run('dart', [
      'run',
      'test/support/database_hot_journal.dart',
      file.path,
    ], runInShell: Platform.isWindows);
    expect(child.exitCode, 73, reason: '${child.stdout} ${child.stderr}');
    expect(await File('${file.path}-journal').length(), greaterThan(512));
    final db = sql.sqlite3.open(file.path, mode: sql.OpenMode.readOnly);
    try {
      expect(
        () => db.select('PRAGMA user_version'),
        throwsA(
          isA<sql.SqliteException>().having(
            (e) => e.extendedResultCode,
            'SQLITE_READONLY_ROLLBACK',
            776,
          ),
        ),
      );
    } finally {
      db.close();
    }
  }

  for (final current in [false, true]) {
    test(
      'recupera journal ${current ? 'actual' : 'legado'} conservando datos y copia previa',
      () async {
        if (current) await prepareAppDatabase(file);
        final before = snapshot(file);
        await interrupt();
        final hashes = {
          for (final suffix in ['', '-journal'])
            suffix: hash(File('${file.path}$suffix')),
        };
        await prepareAppDatabase(file);
        final after = snapshot(file);
        for (final table in before.keys) {
          // La ruta legada agrega columnas; comprobar todos los campos previos.
          expect(
            after[table]!
                .map(
                  (row) => Map.fromEntries(
                    row.entries.where(
                      (e) => before[table]!.first.containsKey(e.key),
                    ),
                  ),
                )
                .toList(),
            before[table],
            reason: table,
          );
        }
        expect(after.containsKey('interrupted_write'), isFalse);
        final preserved = temp.listSync().whereType<Directory>().singleWhere(
          (d) => d.path.contains('pos-before-rollback-'),
        );
        for (final entry in hashes.entries) {
          expect(
            hash(File('${preserved.path}/database${entry.key}')),
            entry.value,
          );
        }
        await prepareAppDatabase(file);
        expect(snapshot(file), after);
      },
    );
  }

  test(
    'rechaza esquema desconocido con journal sin cambiar sus bytes',
    () async {
      final db = sql.sqlite3.open(file.path);
      db.execute('ALTER TABLE sales ADD COLUMN unknown TEXT');
      db.close();
      await interrupt();
      final hashes = {
        for (final suffix in ['', '-journal'])
          suffix: hash(File('${file.path}$suffix')),
      };
      await expectLater(prepareAppDatabase(file), throwsStateError);
      for (final entry in hashes.entries) {
        expect(hash(File('${file.path}${entry.key}')), entry.value);
      }
    },
  );
}
