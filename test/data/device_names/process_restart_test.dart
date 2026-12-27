import 'dart:io';
import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'real Dart process exit between flush/replace recovers latest on next process',
    () async {
      final dir = await Directory.systemTemp.createTemp('pos-s3-process-');
      // flutter_tester is not the standalone Dart executable.
      final dart = Platform.environment['DART_SDK'] == null
          ? 'dart'
          : '${Platform.environment['DART_SDK']}/bin/dart';
      Future<ProcessResult> probe(List<String> args) => Process.run(dart, [
        'run',
        'test/support/device_names/restart_probe.dart',
        dir.path,
        ...args,
      ]);
      try {
        expect((await probe(['A'])).exitCode, 0);
        final cut = await probe(['B', 'staged']);
        expect(cut.exitCode, 73, reason: cut.stderr.toString());
        final read = await probe(['read']);
        expect(read.exitCode, 0, reason: read.stderr.toString());
        final recovered =
            jsonDecode((read.stdout as String).split('S3_STATE ').last) as Map;
        expect(recovered['local_alias'], 'B');
        expect(recovered['local_revision'], '2');
      } finally {
        await dir.delete(recursive: true);
      }
    },
  );
}
