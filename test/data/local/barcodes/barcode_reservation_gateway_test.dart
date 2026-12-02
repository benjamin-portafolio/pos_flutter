import 'dart:convert';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pos_flutter/application/sync/sync_endpoint_config.dart';
import 'package:pos_flutter/data/local/barcodes/http_barcode_reservation_gateway.dart';

void main() {
  HttpBarcodeReservationGateway gateway(MockClient client) =>
      HttpBarcodeReservationGateway(
        client: client,
        endpoint: SyncEndpointConfig(initialBaseUrl: 'http://pos.test'),
        installationId: 'tablet',
      );
  test(
    'serializes installation and stable intent, preserving textual codes and ranges',
    () async {
      final client = MockClient((request) async {
        expect(request.url.path, '/sync/barcodes/reserve');
        expect(jsonDecode(request.body), {
          'installation_id': 'tablet',
          'request_id': 'same-intent',
          'kind': 'single',
        });
        return http.Response(
          jsonEncode({
            'barcode': '00123',
            'range_start': '1',
            'range_end': '1',
          }),
          201,
        );
      });
      addTearDown(client.close);
      expect(await gateway(client).reserve('same-intent', 'single'), {
        'barcode': '00123',
        'range_start': '1',
        'range_end': '1',
      });
    },
  );
  test(
    'shows the server exhaustion reason instead of losing it behind an HTTP status',
    () async {
      final client = MockClient(
        (_) async => http.Response(
          jsonEncode({'message': 'Espacio de códigos agotado.'}),
          409,
        ),
      );
      addTearDown(client.close);
      await expectLater(
        gateway(client).reserve('same-intent', 'single'),
        throwsA(
          isA<StateError>().having(
            (e) => e.message,
            'message',
            contains('agotado'),
          ),
        ),
      );
    },
  );
  test('non-JSON responses retain a retry-safe error', () async {
    final client = MockClient((_) async => http.Response('unavailable', 503));
    addTearDown(client.close);
    await expectLater(
      gateway(client).reserve('same-intent', 'single'),
      throwsA(
        isA<StateError>().having(
          (e) => e.message,
          'message',
          contains('misma solicitud'),
        ),
      ),
    );
  });
  test(
    'new clients request compact format explicitly and preserve the same retry id',
    () async {
      final client = MockClient((request) async {
        expect(jsonDecode(request.body), {
          'installation_id': 'tablet',
          'request_id': 'compact-intent',
          'kind': 'block',
          'format_version': 2,
        });
        return http.Response(
          jsonEncode({
            'format_version': 2,
            'range_start': '1',
            'range_end': '100',
          }),
          201,
        );
      });
      addTearDown(client.close);
      expect(
        (await gateway(client).reserve(
          'compact-intent',
          'block',
          formatVersion: 2,
        ))['format_version'],
        2,
      );
    },
  );
}
