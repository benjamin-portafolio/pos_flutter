import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/data/local/device_names/file_device_names_repository.dart';
import 'package:pos_flutter/data/local/device_names/durable_device_file.dart';
import '../../support/device_names/fixture.dart' as f;

void main() {
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pos-names-s3-');
  });
  tearDown(() async {
    await dir.delete(recursive: true);
  });
  test(
    'standalone edit/reset, reopen and observe are durable, without queue/number',
    () async {
      final info = f.Information();
      final s = f.service(dir, server: () => false, information: info);
      await s.load();
      expect((await s.read()).displayName, 'Samsung Galaxy Tab A9');
      final updates = s.watch().take(2).toList();
      await Future<void>.delayed(Duration.zero);
      await s.personalize('  Caja á  ');
      expect((await updates).last.displayName, 'Caja á');
      await s.dispose();
      final reopened = f.service(dir, server: () => false, information: info);
      final own = await reopened.read();
      expect(own.displayName, 'Caja á');
      expect(own.state.intent, isNull);
      expect(own.state.request, isNull);
      expect(own.confirmedProfile, isNull);
      expect(info.calls, 1);
      await reopened.reset();
      expect(
        (await f.service(dir, server: () => false).read()).displayName,
        'Samsung Galaxy Tab A9',
      );
    },
  );
  for (final cut in ['staged', 'backup', 'replaced']) {
    test('restart recovers newest valid after cut at $cut', () async {
      final initial = f.service(dir);
      await initial.load();
      await initial.personalize('A');
      final failing = f.service(
        dir,
        cut: (boundary) async {
          if (boundary == cut) {
            throw const FileSystemException('simulated process cut');
          }
        },
      );
      await failing.load();
      await expectLater(
        failing.personalize('B'),
        throwsA(isA<FileSystemException>()),
      );
      final recovered = await f.service(dir).read();
      expect(recovered.displayName, 'B');
      expect(recovered.state.intent!['custom_name'], 'B');
      expect(recovered.state.localRevision, '3');
    });
  }
  test('torn stage/main retain last valid and corrupt evidence', () async {
    final s = f.service(dir);
    await s.load();
    await s.personalize('A');
    await s.personalize('B');
    final main = File('${dir.path}/device_names.v1.json');
    await main.writeAsString('{cut');
    await File('${main.path}.next').writeAsString('bad');
    final recovered = f.service(dir);
    expect((await recovered.read()).displayName, 'A');
    await recovered.personalize('C');
    expect(
      dir.listSync().whereType<File>().where(
        (f) => f.path.contains('.corrupt-'),
      ),
      hasLength(2),
    );
  });
  test('two repository instances serialize revisions and aliases', () async {
    final a = f.service(dir), b = f.service(dir);
    await a.load();
    await b.load();
    await Future.wait([a.personalize('A'), b.personalize('B')]);
    final s = (await FileDeviceNamesRepository(dir).read())!;
    expect(s.localRevision, '3');
    expect(s.localAlias, 'B');
  });
  for (final suffix in ['', '.next', '.last-valid']) {
    test(
      'checksum mismatch in $suffix preserves exact diagnostic bytes',
      () async {
        final service = f.service(dir);
        await service.load();
        await service.personalize('A');
        final main = File('${dir.path}/device_names.v1.json');
        final original = await main.readAsString();
        final tampered = jsonDecode(original) as Map<String, dynamic>;
        tampered['local_alias'] = 'tampered';
        final bytes = utf8.encode(jsonEncode(tampered));
        await File('${main.path}$suffix').writeAsBytes(bytes, flush: true);
        final recovered = f.service(dir);
        expect((await recovered.read()).displayName, isNot('tampered'));
        await recovered.personalize('recovered');
        final diagnostics = dir
            .listSync()
            .whereType<File>()
            .where((entry) => entry.path.contains('$suffix.corrupt-'))
            .toList();
        expect(diagnostics, hasLength(1));
        expect(await diagnostics.single.readAsBytes(), bytes);
      },
    );
  }
  for (final suffix in ['.next', '.last-valid']) {
    test(
      'highest valid write_revision wins even when newest is $suffix',
      () async {
        final service = f.service(dir);
        await service.load();
        final main = File('${dir.path}/device_names.v1.json');
        final newest = (await FileDeviceNamesRepository(dir).read())!
            .withValues({
              'write_revision': '9007199254740993',
              'local_alias': 'newest',
            })
            .toJson();
        await File('${main.path}$suffix').writeAsString(
          deviceCanonical({...newest, 'checksum': deviceChecksum(newest)}),
          flush: true,
        );
        final recovered = (await FileDeviceNamesRepository(dir).read())!;
        expect(recovered.localAlias, 'newest');
        expect(recovered.writeRevision, '9007199254740993');
        await service.personalize('next');
        expect(
          (await FileDeviceNamesRepository(dir).read())!.writeRevision,
          '9007199254740994',
        );
      },
    );
  }
  test(
    'real filesystem write failure reports error and no saved notification',
    () async {
      final service = f.service(dir);
      await service.load();
      final main = File('${dir.path}/device_names.v1.json');
      final before = await main.readAsBytes();
      // A directory at the staging path makes the actual OS write fail.
      await Directory('${main.path}.next').create();
      final observed = <String>[];
      final subscription = service.watch().listen(
        (v) => observed.add(v.displayName),
      );
      try {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await expectLater(
          service.personalize('unsaved'),
          throwsA(isA<FileSystemException>()),
        );
        expect(observed, ['Samsung Galaxy Tab A9']);
        expect(await main.readAsBytes(), before);
      } finally {
        await subscription.cancel();
        await service.dispose();
      }
    },
  );
  test(
    'failed durable write does not report success or notify observers',
    () async {
      final base = f.service(dir);
      await base.load();
      final s = f.service(
        dir,
        cut: (_) async {
          throw const FileSystemException('disk');
        },
      );
      await s.load();
      final observed = <String>[];
      final sub = s.watch().listen((v) => observed.add(v.displayName));
      await Future<void>.delayed(const Duration(milliseconds: 10));
      await expectLater(
        s.personalize('B'),
        throwsA(isA<FileSystemException>()),
      );
      expect(observed, ['Samsung Galaxy Tab A9']);
      await sub.cancel();
    },
  );
}
