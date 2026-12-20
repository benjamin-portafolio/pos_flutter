import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';

import '../../test/support/loyalty_overview_volume_fixture.dart';
import '../../test/support/loyalty_redemption_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'exporta exclusivamente el fixture nuevo de P32',
    () async {
      final root = Directory('${Directory.current.path}/build/s4-profile');
      await root.create(recursive: true);
      final metadata = <String, Object?>{'isolated_fixture': true, 'modes': {}};
      for (final mode in AppMode.values) {
        final target = File('${root.path}/${mode.storageValue}.sqlite');
        if (await target.exists()) {
          throw StateError(
            'El fixture ya existe; conserva su evidencia antes de regenerar: ${target.path}',
          );
        }
        final h = LoyaltyRedemptionHarness(mode: mode);
        try {
          final fixture = LoyaltyOverviewVolumeFixture(h);
          await fixture.build();
          expect(fixture.counts['clientes'], 5000);
          expect(fixture.counts['sales'], 50000);
          await h.db.customStatement(
            "VACUUM INTO '${target.path.replaceAll("'", "''")}'",
          );
          (metadata['modes'] as Map)[mode.storageValue] = {
            'tables': fixture.counts,
            'preparation_us': fixture.preparationMicros,
            'bytes': await target.length(),
          };
        } finally {
          await h.db.close();
          await h.config.dispose();
        }
      }
      await File(
        '${root.path}/fixture-origin.json',
      ).writeAsString(const JsonEncoder.withIndent('  ').convert(metadata));
    },
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
