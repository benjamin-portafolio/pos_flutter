import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/recovery/recovery_snapshot.dart';
import 'package:pos_flutter/data/local/recovery/recovery_bootstrap_row_mapper.dart';
import 'package:pos_flutter/data/local/recovery/recovery_row_mapper.dart';

class _Snapshot implements RecoverySnapshot {
  _Snapshot(this.saleId, this.payload);
  final String saleId;
  final Map<String, Object?> payload;
  @override
  Map<String, Object?>? event(String id) => {
    'event_type': 'venta_confirmada',
    'payload': jsonEncode(payload),
  };
  @override
  Map<String, Object?>? rowByKey(String table, String column, String value) =>
      table == 'sales' && value == saleId
      ? {
          'status': 'confirmada',
          'created_event_id': '00000000-0000-4000-8000-000000000070',
        }
      : null;
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

void main() {
  final corpus = jsonDecode(
    File('contracts/line_pricing/v1.json').readAsStringSync(),
  );
  final old = jsonDecode(
    File('contracts/offer_pricing/v2.json').readAsStringSync(),
  );
  for (final id in [
    'V3-manual',
    'V3-normal',
    'V3-offer',
    'V3-helper-null',
    'V3-helper-string',
  ]) {
    test(
      'bootstrap y recuperación física/lógica exacta $id; adulteración rechazada',
      () async {
        final c = (corpus['cases'] as List).firstWhere((c) => c['id'] == id);
        final snapshot = Map<String, Object?>.from(c['input'] as Map);
        final payload = Map<String, Object?>.from(
          jsonDecode(jsonEncode(old['sale'])) as Map,
        );
        payload.addAll({
          'pricing_contract_version': 3,
          'pricing_mode': 'normal',
          'total_minor': c['expected']['value'],
          'received_minor': c['expected']['value'],
          'change_minor': 0,
        });
        final line = Map<String, Object?>.from(
          (payload['lines'] as List).single as Map,
        );
        line['snapshot'] = snapshot;
        payload['lines'] = [line];
        final logical = <String, Object?>{
          'sale_item_id': line['sale_item_id'],
          'sale_id': '00000000-0000-4000-8000-000000000002',
          'variant_id': snapshot['variant_id'],
          'active': true,
          'version': 1,
          'created_event_id': '00000000-0000-4000-8000-000000000070',
          'last_event_id': '00000000-0000-4000-8000-000000000070',
          'last_server_sequence': '1',
          'total_minor': '${c['expected']['value']}',
          'sort_order': 0,
          'snapshot': line,
        };
        final mapper = RecoveryBootstrapRowMapper(
          convert: (field, type, value) => type == 'boolean'
              ? (value == true ? 1 : 0)
              : type == 'bigint'
              ? int.parse('$value')
              : value,
          lookup: (_, _) async => null,
        );
        final local = (await mapper.map('sale_items', logical)).single.values;
        expect(local.containsKey('manual_price_metadata'), false);
        expect(
          local['consumption_configuration_key_present'],
          snapshot.containsKey('consumption_configuration_key') ? 1 : 0,
        );
        final result = RecoveryRowMapper(
          _Snapshot(logical['sale_id'] as String, payload),
        ).map('sale_items', local)!;
        expect(result['snapshot'], line);
        final changed = {...local, 'manual_price_metadata_json': '{}'};
        expect(
          () => RecoveryRowMapper(
            _Snapshot(logical['sale_id'] as String, payload),
          ).map('sale_items', changed),
          throwsStateError,
        );
      },
    );
  }
}
