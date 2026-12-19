import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:drift/drift.dart' show driftRuntimeOptions;
import 'package:uuid/uuid.dart';
import 'package:pos_flutter/application/sync/models/sync_event.dart';
import 'package:pos_flutter/application/sync/payloads/confirmed_sale_line.dart';
import 'package:pos_flutter/application/sync/payloads/sale_item_snapshot.dart';
import 'package:pos_flutter/application/sync/payloads/venta_confirmada_payload.dart';
import '../support/line_pricing_s5_terminal.dart';

void main() {
  final oldWarnings = driftRuntimeOptions.dontWarnAboutMultipleDatabases;
  setUpAll(() => driftRuntimeOptions.dontWarnAboutMultipleDatabases = true);
  tearDownAll(
    () => driftRuntimeOptions.dontWarnAboutMultipleDatabases = oldWarnings,
  );
  final input = Platform.environment['POS_LINE_S5_HTTP'];
  // Explicit historical-writer fixtures authored in their own wire formats.
  // Never reduce an existing v3 event to make its delivery succeed.
  for (final format in ['legacy', 'v2', 'v3-absent', 'v3-null']) {
    test(
      'S5 HTTP pending $format is delivered intact by the new receiver',
      () async {
        final info = jsonDecode(File(input!).readAsStringSync()) as Map;
        final url = info['url'] as String;
        final dir = Directory('${File(input).parent.path}/compat-$format')
          ..createSync();
        final h = LinePricingS5Terminal(dir, 'compat-$format', url);
        final b = LinePricingS5Terminal(dir, 'reader-$format', url);
        try {
          final ids = await h.create(tracked: false, name: 'S5 $format');
          final catalog = (await h.history.pendingEvents()).single;
          final sent = await h.push(url).pushPendingEvents();
          expect(sent.synced, 1);
          expect(sent.rejected, 0);
          final version = format == 'legacy'
              ? null
              : format == 'v2'
              ? 2
              : 3;
          final snapshot = SaleItemSnapshot(
            variantId: ids.variantId,
            productName: 'S5 $format',
            saleMode: 'unit',
            quantity: 1,
            measuredQuantityAtomic: null,
            unitPriceMinor: 1000,
            standardCostMinor: null,
            priceReferenceQuantityAtomic: null,
            unitCode: null,
            unitSymbol: null,
            unitAtomicFactor: null,
            priceSnapshotVersion: version,
            normalPriceMinorSnapshot: version == null ? null : 1000,
            effectivePriceSource: version == null ? null : 'normal',
            priceSelection: version == null
                ? null
                : version == 2
                ? 'inherit'
                : 'normal',
            priceConfigurationEventId: version == null ? null : catalog.eventId,
            consumptionConfigurationKeyPresent: format != 'v3-absent',
          );
          final payload = VentaConfirmadaPayload(
            paymentId: const Uuid().v4(),
            pricingContractVersion: version,
            pricingMode: version == null ? null : 'normal',
            paymentMethod: 'transfer',
            totalMinor: 1000,
            receivedMinor: 1000,
            changeMinor: 0,
            currency: 'MXN',
            lines: [
              ConfirmedSaleLine(
                id: const Uuid().v4(),
                productId: ids.productId,
                configurationEventId: catalog.eventId,
                snapshot: snapshot,
                consumptionMode: 'none',
                saleUnitId: null,
                consumptions: [],
              ),
            ],
            dependencyEventIds: [catalog.eventId],
          );
          final sale = const Uuid().v4(),
              event = SyncEvent(
                eventId: const Uuid().v4(),
                aggregateType: 'sale',
                aggregateId: sale,
                eventType: 'venta_confirmada',
                deviceId: h.context.deviceId,
                userId: h.context.userId,
                createdAtLocal: DateTime.now(),
                baseVersion: 1,
                payload: payload.toJson(),
              );
          await h.events.appendAndApply(event, refs: payload.refs(sale));
          expect(
            (await h.history.pendingEvents()).single.payload,
            event.payload,
          );
          final report = await h.push(url).pushPendingEvents();
          expect(report.rejected, 0);
          expect(report.synced, 1);
          await b.pull(url).pullAvailableEvents(limit: 2);
          expect(
            (await b.history.eventById(event.eventId))!.payload,
            event.payload,
          );
          final received = (await b.db.saleDao.items(sale)).single.snapshot;
          expect(received.toCapturedJson(), snapshot.toCapturedJson());
          if (version == 3) {
            expect(
              received.toJson().containsKey('consumption_configuration_key'),
              format == 'v3-null',
            );
          }
          File(
            '${File(input).parent.parent.path}/compat-$format.json',
          ).writeAsStringSync(
            const JsonEncoder.withIndent('  ').convert({
              'format': format,
              'payload': event.payload,
              'received': received.toJson(),
              'pending_delivered': true,
            }),
          );
        } finally {
          await h.dispose();
          await b.dispose();
        }
      },
      skip: input == null
          ? 'Requires dedicated S5 PostgreSQL/HTTP harness'
          : false,
    );
  }
}
