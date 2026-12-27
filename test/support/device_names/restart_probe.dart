// Real OS process probe, using the same durable repository as the app.
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'package:ffi/ffi.dart';
import 'package:pos_flutter/application/device_names/contracts/device_metadata.dart';
import 'package:pos_flutter/application/device_names/device_names_state.dart';
import 'package:pos_flutter/data/local/device_names/file_device_names_repository.dart';

Future<void> main(List<String> args) async {
  stdout.writeln(
    'S3_RUNTIME ${jsonEncode({'windows': Platform.isWindows, 'os': Platform.operatingSystem, 'executable': Platform.resolvedExecutable, 'version': Platform.version, 'pid': pid})}',
  );
  if (args[1] == 'observe-atomic') {
    stdout.writeln('S3_OBSERVER_READY');
    var reads = 0;
    while (!File('${args[0]}/done').existsSync()) {
      for (final suffix in ['', '.last-valid']) {
        // Avoid Dart handles that deny FILE_SHARE_DELETE on Windows.
        if (!_completeAtomicSnapshot('${args[0]}/principal.json$suffix')) {
          throw StateError('Missing or partial atomic file: $suffix');
        }
        reads++;
      }
      await Future<void>.delayed(const Duration(milliseconds: 1));
    }
    stdout.writeln('S3_OBSERVER_SNAPSHOTS $reads');
    return;
  }
  final repository = FileDeviceNamesRepository(
    Directory(args[0]),
    afterBoundary: (boundary) async {
      if (args.length > 2 && boundary == args[2]) exit(73);
      if (args[1] == 'increment' && boundary == 'staged') {
        await Future<void>.delayed(const Duration(milliseconds: 5));
      }
      if (args[1] == 'hold' && boundary == 'staged') {
        stdout.writeln('S3_LOCK_HELD');
        await Future<void>.delayed(const Duration(minutes: 2));
      }
    },
  );
  if (args[1] == 'increment') {
    await File('${args[0]}/ready-$pid').writeAsString('ready', flush: true);
    while (!await File('${args[0]}/go').exists()) {
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    final revisions = <String>[];
    for (var i = 0; i < int.parse(args[2]); i++) {
      final state = await repository.update(
        (s) => s!.withValues({
          'local_alias': '$pid-$i',
          'local_revision': nextDeviceRevision(s.localRevision),
        }),
      );
      revisions.add(state.writeRevision);
    }
    stdout.writeln('S3_REVISIONS ${jsonEncode(revisions)}');
    return;
  }
  if (args[1] == 'read') {
    stdout.write('S3_STATE ${jsonEncode((await repository.read())!.toJson())}');
    return;
  }
  await repository.update(
    (s) =>
        (s ??
                DeviceNamesState.initial(
                  'process-device',
                  DeviceMetadata.fromJson({
                    'platform': 'windows',
                    'manufacturer': null,
                    'model_code': null,
                    'model_label': null,
                  }),
                ))
            .withValues({
              'local_alias': args[1],
              'local_revision': s == null
                  ? '1'
                  : nextDeviceRevision(s.localRevision),
            }),
  );
}

bool _completeAtomicSnapshot(String path) {
  if (!Platform.isWindows) {
    final stat = File(path).statSync();
    return stat.type == FileSystemEntityType.file && stat.size == 32;
  }
  final attributes = DynamicLibrary.open('kernel32.dll')
      .lookupFunction<
        Int32 Function(Pointer<Utf16>, Int32, Pointer<Void>),
        int Function(Pointer<Utf16>, int, Pointer<Void>)
      >('GetFileAttributesExW');
  final name = path.toNativeUtf16();
  // WIN32_FILE_ATTRIBUTE_DATA: attributes, 3 FILETIMEs, size high/low.
  final data = calloc<Uint32>(9);
  try {
    return attributes(name, 0, data.cast()) != 0 &&
        data[0] & 0x10 == 0 &&
        data[7] == 0 &&
        data[8] == 32;
  } finally {
    calloc.free(name);
    calloc.free(data);
  }
}
