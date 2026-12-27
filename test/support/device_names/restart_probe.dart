// Real OS process probe, using the same durable repository as the app.
import 'dart:convert';
import 'dart:io';
import 'package:pos_flutter/application/device_names/contracts/device_metadata.dart';
import 'package:pos_flutter/application/device_names/device_names_state.dart';
import 'package:pos_flutter/data/local/device_names/file_device_names_repository.dart';

Future<void> main(List<String> args) async {
  final repository = FileDeviceNamesRepository(
    Directory(args[0]),
    afterBoundary: (boundary) async {
      if (args.length > 2 && boundary == args[2]) exit(73);
    },
  );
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
