import 'dart:io';
import 'package:sqlite3/sqlite3.dart';

// Fuerza páginas sin confirmar a disco y termina sin cerrar SQLite.
void main(List<String> args) {
  final db = sqlite3.open(args.single);
  db.execute('PRAGMA journal_mode=DELETE');
  db.execute('PRAGMA cache_size=1');
  db.execute('BEGIN IMMEDIATE');
  db.execute("UPDATE products SET name='NO CONFIRMADO'");
  db.execute('CREATE TABLE interrupted_write(value BLOB)');
  db.execute('INSERT INTO interrupted_write VALUES (zeroblob(1048576))');
  exit(73);
}
