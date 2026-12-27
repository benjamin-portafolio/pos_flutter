import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/data/local/device_names/durable_device_file.dart';
import '../../support/device_names/dart_executable.dart';

void main() {
  late Directory dir;
  // flutter_tester is never a standalone Dart executable. Windows needs .exe.
  final dart = realDartExecutable();
  List<String> arguments(List<String> args) => [
    'run',
    'test/support/device_names/restart_probe.dart',
    dir.path,
    ...args,
  ];
  Future<ProcessResult> probe(List<String> args) =>
      Process.run(dart, arguments(args)).timeout(const Duration(seconds: 45));
  Map<String, dynamic> record(ProcessResult result, String marker) {
    expect(result.exitCode, 0, reason: '${result.stdout}\n${result.stderr}');
    return jsonDecode((result.stdout as String).split(marker).last.trim())
        as Map<String, dynamic>;
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pos-s3-process-');
  });
  tearDown(() async => dir.delete(recursive: true));

  for (final boundary in ['staged', 'backup', 'replaced']) {
    test(
      'real process exit at $boundary recovers highest write_revision',
      () async {
        expect((await probe(['A'])).exitCode, 0);
        // Populate .last-valid so both native replacement destinations exist.
        expect((await probe(['A2'])).exitCode, 0);
        final cut = await probe(['B', boundary]);
        expect(cut.exitCode, 73, reason: '${cut.stdout}\n${cut.stderr}');
        final runtime =
            jsonDecode((cut.stdout as String).split('S3_RUNTIME ').last.trim())
                as Map;
        expect(runtime['windows'], Platform.isWindows);
        expect(
          (runtime['executable'] as String).toLowerCase(),
          endsWith(Platform.isWindows ? 'dart.exe' : 'dart'),
        );
        final recovered = record(await probe(['read']), 'S3_STATE ');
        expect(recovered['local_alias'], 'B');
        expect(recovered['local_revision'], '3');
        expect(recovered['write_revision'], '3');
        stdout.writeln('S3_CUT $boundary ${jsonEncode(runtime)} recovered=3');
      },
    );
  }

  test(
    'four OS processes serialize 48 writes without duplicate revisions',
    () async {
      expect((await probe(['A'])).exitCode, 0);
      final processes = <Process>[];
      final results = <Future<ProcessResult>>[];
      try {
        for (var i = 0; i < 4; i++) {
          final process = await Process.start(
            dart,
            arguments(['increment', '12']),
          );
          processes.add(process);
          final output = utf8.decoder.bind(process.stdout).join();
          final errors = utf8.decoder.bind(process.stderr).join();
          Future<ProcessResult> collect() async => ProcessResult(
            process.pid,
            await process.exitCode,
            await output,
            await errors,
          );
          results.add(collect());
        }
        await (() async {
          while (dir.listSync().where((f) => f.path.contains('ready-')).length <
              4) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
        })().timeout(const Duration(seconds: 30));
        await File('${dir.path}/go').writeAsString('go', flush: true);
        final revisions = <int>[];
        for (final result in await Future.wait(
          results,
        ).timeout(const Duration(seconds: 60))) {
          expect(
            result.exitCode,
            0,
            reason: '${result.stdout}\n${result.stderr}',
          );
          revisions.addAll(
            (jsonDecode(
                      (result.stdout as String)
                          .split('S3_REVISIONS ')
                          .last
                          .trim(),
                    )
                    as List)
                .map((r) => int.parse(r as String)),
          );
        }
        revisions.sort();
        expect(revisions, List.generate(48, (i) => i + 2));
        final state = record(await probe(['read']), 'S3_STATE ');
        expect(state['local_revision'], '49');
        expect(state['write_revision'], '49');
        final main =
            jsonDecode(
                  await File('${dir.path}/device_names.v1.json').readAsString(),
                )
                as Map;
        final backup =
            jsonDecode(
                  await File(
                    '${dir.path}/device_names.v1.json.last-valid',
                  ).readAsString(),
                )
                as Map;
        expect(main['write_revision'], '49');
        expect(backup['write_revision'], '48');
        for (final file in [main, backup]) {
          final checksum = file.remove('checksum');
          expect(checksum, deviceChecksum(file));
        }
        expect(
          await File('${dir.path}/device_names.v1.json.next').exists(),
          false,
        );
        stdout.writeln(
          'S3_CONCURRENCY pids=${processes.map((p) => p.pid).toList()} revisions=$revisions',
        );
      } finally {
        for (final process in processes) {
          process.kill();
        }
        await Future.wait(processes.map((p) => p.exitCode));
      }
    },
    timeout: const Timeout(Duration(minutes: 2)),
  );

  test(
    'OS termination releases writer lock and next process recovers stage',
    () async {
      expect((await probe(['A'])).exitCode, 0);
      final held = await Process.start(dart, arguments(['hold']));
      final ready = Completer<void>();
      final subscription = utf8.decoder
          .bind(held.stdout)
          .transform(const LineSplitter())
          .listen((line) {
            if (line == 'S3_LOCK_HELD') ready.complete();
          });
      final errors = utf8.decoder.bind(held.stderr).join();
      try {
        await ready.future.timeout(const Duration(seconds: 30));
        expect(held.kill(), true);
        await held.exitCode.timeout(const Duration(seconds: 10));
        final recovered = record(await probe(['read']), 'S3_STATE ');
        expect(recovered['local_alias'], 'hold');
        expect(recovered['write_revision'], '2');
        expect((await probe(['after-kill'])).exitCode, 0);
        expect(
          record(await probe(['read']), 'S3_STATE ')['write_revision'],
          '3',
        );
        stdout.writeln('S3_TERMINATION pid=${held.pid} recovered=2 next=3');
      } finally {
        held.kill();
        await held.exitCode;
        await errors;
        await subscription.cancel();
      }
    },
  );
}
