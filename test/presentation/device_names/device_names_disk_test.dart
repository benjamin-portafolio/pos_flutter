import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/device_names/device_names_resolver.dart';
import 'package:pos_flutter/data/local/device_names/file_device_directory_repository.dart';
import '../../support/device_names/fixture.dart' as f;

void main() {
  for (final sync in [false, true]) {
    test(
      'resolver after file reopen preserves offline choice and pending state sync=$sync',
      () async {
        final dir = await Directory.systemTemp.createTemp('pos-s4-read-model-');
        final first = f.service(dir, server: () => sync);
        await first.personalize('  Cafe\u0301 de destino 👩‍💻  ');
        final before = await first.read();
        await first.dispose();
        final second = f.service(dir, server: () => sync);
        final names = DeviceNamesResolver(
          service: second,
          directory: FileDeviceDirectoryRepository(dir),
        );
        try {
          await names.refresh();
          // Initial watch and explicit refresh can overlap; await their read-only notification.
          for (var i = 0; names.own == null && i < 20; i++) {
            await Future<void>.delayed(const Duration(milliseconds: 10));
          }
          expect(names.own!.displayName, 'Café de destino 👩‍💻');
          expect(names.own!.deviceId, before.deviceId);
          expect(names.own!.pending, sync);
          expect(names.own!.state.request, isNull);
          expect(names.own!.state.intent != null, sync);
          expect(names.own!.confirmedProfile, isNull);
          expect(names.label('historico'), 'historico');
        } finally {
          names.dispose();
          await second.dispose();
          await dir.delete(recursive: true);
        }
      },
    );
  }
}
