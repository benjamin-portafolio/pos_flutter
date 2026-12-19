import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/sync/payloads/venta_confirmada_payload.dart';

Map<String, Object?> obj(Object? x) => Map<String, Object?>.from(x as Map);
void main() {
  final bytes = File('contracts/line_pricing/v1.json').readAsBytesSync();
  final corpus = obj(jsonDecode(utf8.decode(bytes)));
  test(
    'corpus S1 congelado',
    () => expect(
      sha256.convert(bytes).toString(),
      'c696cac9cc00f80ae11991cbfa49f48fe312c5c84442b95b3a19fa6e992e5824',
    ),
  );
  for (final raw in corpus['cases'] as List) {
    final c = obj(raw);
    if (!['snapshot', 'sale'].contains(c['kind'])) continue;
    test('parser productivo ${c['id']}', () {
      VentaConfirmadaPayload parse() {
        final input = obj(c['input']);
        if (c['kind'] == 'sale') return VentaConfirmadaPayload.fromJson(input);
        final version = input['price_snapshot_version'];
        final p = <String, Object?>{
          if (version != null) ...{
            'pricing_contract_version': version,
            'pricing_mode': c['pricing_mode'] ?? 'normal',
          },
          'payment_id': '00000000-0000-4000-8000-000000000010',
          'payment_method': 'cash',
          'currency': 'MXN',
          // A valid fixture's expected total is independent of production calculation.
          'total_minor': obj(c['expected'])['value'] ?? 5000,
          'received_minor': 9007199254740991,
          'change_minor':
              9007199254740991 - ((obj(c['expected'])['value'] ?? 5000) as int),
          'lines': [
            {
              'sale_item_id': '00000000-0000-4000-8000-000000000003',
              'product_id': '00000000-0000-4000-8000-000000000011',
              'configuration_event_id': '00000000-0000-4000-8000-000000000009',
              'snapshot': input,
              'consumption_mode': 'none',
              'sale_unit_id': input['sale_mode_snapshot'] == 'measured'
                  ? '00000000-0000-4000-8000-000000000099'
                  : null,
              'consumptions': <Object?>[],
            },
          ],
          'dependency_event_ids': [
            '00000000-0000-4000-8000-000000000005',
            '00000000-0000-4000-8000-000000000009',
          ],
        };
        return VentaConfirmadaPayload.fromJson(p);
      }

      if (obj(c['expected']).containsKey('error')) {
        expect(parse, throwsA(anything));
      } else {
        final p = parse();
        expect(p.totalMinor, obj(c['expected'])['value']);
        expect(
          VentaConfirmadaPayload.fromJson(p.toJson()).toJson(),
          p.toJson(),
        );
        if (c['kind'] == 'snapshot' &&
            obj(c['input'])['price_snapshot_version'] == 3) {
          expect(p.lines.single.snapshot.toJson(), c['input']);
        }
      }
    });
  }
}
