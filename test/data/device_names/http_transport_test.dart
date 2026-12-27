import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/sync/sync_network_gate.dart';
import 'package:pos_flutter/data/device_names/http_device_names_transport.dart';
import '../../support/device_names/fixture.dart' as f;

void main() {
  test(
    'real loopback HTTP preserves headers, bigint body, no redirects and gate',
    () async {
      final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
      var requests = 0;
      server.listen((r) async {
        requests++;
        expect(r.headers.value('authorization'), 'Bearer ${'a' * 64}');
        final j = jsonDecode(await utf8.decoder.bind(r).join()) as Map;
        expect(j['local_revision'], '9007199254740993');
        r.response.statusCode = 307;
        r.response.headers.set('Location', '/must-not-follow');
        await r.response.close();
      });
      var serverSync = true;
      final gate = SyncNetworkGate(isServerSync: () => serverSync);
      final transport = HttpDeviceNamesTransport(gate);
      final target = f.target(endpoint: 'http://127.0.0.1:${server.port}');
      final result = await transport.send(
        target,
        'POST',
        '/sync/devices/self/register',
        body: {'local_revision': '9007199254740993'},
      );
      expect(result.status, 307);
      expect(requests, 1);
      serverSync = false;
      await expectLater(
        transport.send(target, 'GET', '/sync/devices'),
        throwsStateError,
      );
      expect(requests, 1);
      transport.close();
      await server.close(force: true);
    },
  );
  test('timeout keeps HTTP lease until underlying response drains', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final received = Completer<HttpRequest>();
    server.listen(received.complete);
    final gate = SyncNetworkGate(isServerSync: () => true);
    final transport = HttpDeviceNamesTransport(
      gate,
      timeout: const Duration(milliseconds: 30),
    );
    final operation = transport.send(
      f.target(endpoint: 'http://127.0.0.1:${server.port}'),
      'GET',
      '/sync/devices',
    );
    await expectLater(operation, throwsA(isA<TimeoutException>()));
    var drained = false;
    final pause = gate.pause().then((_) => drained = true);
    await Future<void>.delayed(const Duration(milliseconds: 10));
    expect(drained, false);
    final r = await received.future;
    r.response.write('{}');
    await r.response.close();
    await pause;
    expect(drained, true);
    transport.close();
    await server.close(force: true);
  });
}
