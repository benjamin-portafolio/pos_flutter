import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/reports/reports_password_credential.dart';
import 'package:pos_flutter/data/local/reports/reports_access_file_store.dart';

void main() {
  late Directory directory;
  late ReportsAccessFileStore store;
  late File file;
  setUp(() async {
    directory = await Directory.systemTemp.createTemp('reports-access-');
    store = ReportsAccessFileStore(directoryProvider: () async => directory);
    file = File('${directory.path}/reports_access.json');
  });
  tearDown(() => directory.delete(recursive: true));

  test(
    'por defecto desactivado; persiste al recrear store y permite quitar/poner',
    () async {
      expect(await store.read(), isNull);
      final credential = ReportsPasswordCredential(
        salt: List.filled(16, 1),
        hash: List.filled(32, 2),
      );
      await store.write(credential);
      final restarted = ReportsAccessFileStore(
        directoryProvider: () async => directory,
      );
      expect((await restarted.read())!.toJson(), credential.toJson());
      expect(await File('${file.path}.pending').exists(), isFalse);
      await restarted.write(null);
      expect(await store.read(), isNull);
      await store.write(credential);
      expect((await restarted.read())!.toJson(), credential.toJson());
      expect(directory.listSync().map((entry) => entry.path), [file.path]);
    },
  );

  test(
    'corrupción y formatos desconocidos se conservan y nunca abren Informes',
    () async {
      for (final value in [
        'no-json',
        '{}',
        '[]',
        '{"version":2,"credential":null}',
        '{"version":1,"credential":"clave"}',
        jsonEncode({
          'version': 1,
          'credential': {'algorithm': 'sha256'},
        }),
        jsonEncode({
          'version': 1,
          'credential': {
            'algorithm': 'pbkdf2-hmac-sha256',
            'iterations': 600000,
            'salt': base64Encode([1]),
            'hash': base64Encode(List.filled(32, 2)),
          },
        }),
      ]) {
        await file.writeAsString(value);
        await expectLater(store.read(), throwsFormatException);
        expect(await file.readAsString(), value);
      }
    },
  );

  test(
    'primer guardado interrumpido no se interpreta como desactivado',
    () async {
      await File('${file.path}.pending').writeAsString('incompleto');
      await expectLater(store.read(), throwsFormatException);
    },
  );

  test('escritura fallida conserva el verificador anterior', () async {
    final credential = ReportsPasswordCredential(
      salt: List.filled(16, 1),
      hash: List.filled(32, 2),
    );
    await store.write(credential);
    await Directory('${file.path}.pending').create();
    await expectLater(store.write(null), throwsA(isA<FileSystemException>()));
    expect((await store.read())!.toJson(), credential.toJson());
  });
}
