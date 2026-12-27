import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/device_names/device_names_publisher.dart';
import 'package:pos_flutter/application/device_names/device_names_response.dart';
import 'package:pos_flutter/application/device_names/device_names_target.dart';
import 'package:pos_flutter/application/device_names/contracts/device_scope.dart';
import 'package:pos_flutter/data/local/device_names/file_device_directory_repository.dart';
import '../../support/device_names/fixture.dart' as f;

void main() {
  late Directory dir;
  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pos-names-directory-');
  });
  tearDown(() async {
    await dir.delete(recursive: true);
  });
  test('empty first page cannot erase a prior nonempty registry', () async {
    final cache = FileDeviceDirectoryRepository(dir);
    await cache.publish(f.scope, '1', [f.profile(id: 'prior')]);
    await expectLater(cache.publish(f.scope, '2', []), throwsA(anything));
    expect((await cache.read(f.scope))!.single.deviceId, 'prior');
  });

  for (final failure in [
    'network',
    'mixed_revision',
    'duplicate',
    'order',
    'cycle',
    'empty',
    'epoch',
  ]) {
    test(
      'partial $failure keeps prior complete cache, including after restart',
      () async {
        final service = f.service(dir);
        await service.load();
        final cache = FileDeviceDirectoryRepository(dir);
        await cache.publish(f.scope, '1', [f.profile(id: 'prior')]);
        DeviceNamesTarget? target = f.target();
        var pages = 0;
        final p = DeviceNamesPublisher(
          service: service,
          directory: cache,
          target: () => target,
          retryEnabled: false,
          invalidateCapability: () async {},
          transport: f.Transport((t, m, path, body) async {
            if (path.endsWith('/self')) {
              return DeviceNamesResponse(200, f.profile().toJson());
            }
            pages++;
            if (pages == 1) {
              return f.page(
                [f.profile(id: 'a')],
                cursor: 'next',
                revision: '2',
              );
            }
            if (failure == 'network') throw const SocketException('cut');
            if (failure == 'epoch') target = f.target(epoch: 2);
            return f.page(
              failure == 'empty'
                  ? []
                  : [
                      f.profile(
                        id: ['order', 'duplicate'].contains(failure)
                            ? 'a'
                            : 'b',
                      ),
                    ],
              revision: failure == 'mixed_revision' ? '3' : '2',
              cursor: failure == 'cycle' ? 'next' : null,
            );
          }),
        );
        await p.synchronize();
        final cached = await FileDeviceDirectoryRepository(dir).read(f.scope);
        if (failure == 'empty') {
          // Empty final page is valid, but cannot erase first-page entries.
          expect(cached!.map((p) => p.deviceId), ['a']);
        } else {
          expect(cached!.map((p) => p.deviceId), ['prior']);
        }
      },
    );
  }
  test(
    'validated pages use PostgreSQL UTF-8 order and publish together',
    () async {
      final service = f.service(dir);
      await service.load();
      final cache = FileDeviceDirectoryRepository(dir);
      var pages = 0;
      final p = DeviceNamesPublisher(
        service: service,
        directory: cache,
        target: () => f.target(),
        retryEnabled: false,
        invalidateCapability: () async {},
        transport: f.Transport((t, m, path, body) async {
          if (path.endsWith('/self')) {
            return DeviceNamesResponse(200, f.profile().toJson());
          }
          pages++;
          if (pages == 1) {
            return f.page(
              [f.profile(id: '\ue000')],
              cursor: 'next',
              revision: '2',
            );
          }
          expect(await cache.read(f.scope), isNull);
          return f.page([f.profile(id: '😀')], revision: '2');
        }),
      );
      await p.synchronize();
      expect((await cache.read(f.scope))!.map((p) => p.deviceId), [
        '\ue000',
        '😀',
      ]);
    },
  );
  test(
    'checksum corruption recovers previous valid directory, other scope is hidden',
    () async {
      final cache = FileDeviceDirectoryRepository(dir);
      await cache.publish(f.scope, '1', [f.profile(id: 'one')]);
      await cache.publish(f.scope, '2', [f.profile(id: 'two')]);
      await File(
        '${dir.path}/device_directory.${f.scope.registryId}.v1.json',
      ).writeAsString('corrupt');
      expect(
        (await FileDeviceDirectoryRepository(
          dir,
        ).read(f.scope))!.single.deviceId,
        'one',
      );
      final other = DeviceScope(
        registryId: f.scope.registryId,
        serverInstanceId: f.scope.serverInstanceId,
        generationId: '44444444-4444-4444-8444-444444444444',
      );
      expect(await cache.read(other), isNull);
    },
  );
}
