import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/data/local/device_names/device_atomic_replace.dart';
import '../../support/device_names/dart_executable.dart';

void main() {
  test(
    'native replacement overwrites existing main and last-valid without delete',
    () async {
      final dir = await Directory.systemTemp.createTemp('pos-s3-native-á-');
      Process? observer;
      Future<String>? errors;
      StreamSubscription<String>? subscription;
      var reads = 0;
      try {
        final main = File('${dir.path}/principal.json');
        final backup = File('${dir.path}/principal.json.last-valid');
        final stage = File('${dir.path}/principal.json.next');
        await main.writeAsString('original'.padRight(32), flush: true);
        await backup.writeAsString('older'.padRight(32), flush: true);
        observer = await Process.start(realDartExecutable(), [
          'run',
          'test/support/device_names/restart_probe.dart',
          dir.path,
          'observe-atomic',
        ]);
        errors = utf8.decoder.bind(observer.stderr).join();
        final ready = Completer<void>();
        final outputDone = Completer<void>();
        subscription = utf8.decoder
            .bind(observer.stdout)
            .transform(const LineSplitter())
            .listen((line) {
              if (line == 'S3_OBSERVER_READY') ready.complete();
              if (line.startsWith('S3_OBSERVER_SNAPSHOTS ')) {
                reads = int.parse(line.split(' ').last);
              }
            }, onDone: outputDone.complete);
        await ready.future.timeout(const Duration(seconds: 30));
        for (var i = 0; i < 40; i++) {
          await stage.writeAsString('value-$i'.padRight(32), flush: true);
          await deviceAtomicReplace(stage, main);
          expect((await main.readAsString()).trimRight(), 'value-$i');
          expect(await stage.exists(), false);
          await stage.writeAsString('backup-$i'.padRight(32), flush: true);
          await deviceAtomicReplace(stage, backup);
          expect((await backup.readAsString()).trimRight(), 'backup-$i');
        }
        await expectLater(
          deviceAtomicReplace(stage, main),
          throwsA(isA<FileSystemException>()),
        );
        expect((await main.readAsString()).trimRight(), 'value-39');
        await File('${dir.path}/done').writeAsString('done');
        expect(
          await observer.exitCode.timeout(const Duration(seconds: 10)),
          0,
          reason: await errors,
        );
        await outputDone.future;
        expect(reads, greaterThan(0));
        stdout.writeln(
          'S3_NATIVE windows=${Platform.isWindows} executable=${Platform.resolvedExecutable} '
          'replacement=${Platform.isWindows ? "kernel32.dll!MoveFileExW flags=0x9" : "rename"} '
          'existing-destination-successes=80 missing-source-preserves-target=true observer-snapshots=$reads',
        );
      } finally {
        observer?.kill();
        if (observer != null) await observer.exitCode;
        await subscription?.cancel();
        await dir.delete(recursive: true);
      }
    },
  );
}
