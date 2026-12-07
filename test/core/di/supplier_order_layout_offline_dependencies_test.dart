import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/commands/proveedores/save_supplier_order_layout_command.dart';
import 'package:pos_flutter/application/commands/proveedores/supplier_order_layout_command_service.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/sync/payloads/supplier_order_layout_saved_payload.dart';
import 'package:pos_flutter/application/sync/projections/supplier_order_layout_store.dart';
import 'package:pos_flutter/application/sync/sync_capability_store.dart';
import 'package:pos_flutter/application/sync/sync_endpoint_config.dart';
import 'package:pos_flutter/core/di/injection.dart';
import 'package:pos_flutter/data/local/config/app_config_file_store.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/domain/repositories/supplier_order_repository.dart';

import '../../support/product_supplier_harness.dart';
import '../../application/commands/proveedores/supplier_order_layout_test.dart'
    show seedLayout, candidateIds;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('plugins.flutter.io/path_provider');
  const printing = MethodChannel('pos/bluetooth_printer');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  late Directory directory;

  setUp(() async {
    directory = await Directory.systemTemp.createTemp('layout-offline-di-');
    messenger.setMockMethodCallHandler(channel, (_) async => directory.path);
    messenger.setMockMethodCallHandler(printing, (_) async => null);
  });
  tearDown(() async {
    if (getIt.isRegistered<AppDatabase>()) await getIt<AppDatabase>().close();
    await getIt.reset();
    messenger.setMockMethodCallHandler(channel, null);
    messenger.setMockMethodCallHandler(printing, null);
    await directory.delete(recursive: true);
  });

  for (final mode in AppMode.values) {
    for (final knownCapabilities in <List<String>?>[null, []]) {
      test(
        '${mode.name}, capacidades=$knownCapabilities: DI real guarda y reabre offline',
        () async {
          var networkCalls = 0;
          await HttpOverrides.runZoned(
            () async {
              final config = AppConfig.initial.copyWith(mode: mode);
              await AppConfigFileStore().saveConfig(config);
              await setupDependencyInjection();
              final endpoint = getIt<SyncEndpointConfig>().baseUrl;
              final capabilities = getIt<SyncCapabilityStore>();
              if (knownCapabilities != null) {
                await capabilities.write(endpoint, knownCapabilities);
              }
              expect(await capabilities.read(endpoint), knownCapabilities);
              // Seed the local catalog through its commands; exercise the actual
              // DI registration for layout capture, with no compatibility fake.
              final seed = ProductSupplierHarness(
                database: getIt<AppDatabase>(),
                mode: mode,
              );
              final supplier = await seedLayout(seed);
              final original = await candidateIds(seed, supplier);
              await seed.tracking.config.dispose();
              await getIt<SupplierOrderLayoutCommandService>().save(
                SaveSupplierOrderLayoutCommand(
                  supplierId: supplier,
                  base: null,
                  variantIds: original.reversed.toList(),
                ),
              );
              await restartDependencyInjection(previousConfig: config);
              final store = getIt<SupplierOrderLayoutStore>();
              final persisted = (await store.find(supplier))!;
              expect(persisted.variantIds, original.reversed.toList());
              expect(persisted.version, 1);
              // The same pending chain must remain editable after reopening.
              await getIt<SupplierOrderLayoutCommandService>().save(
                SaveSupplierOrderLayoutCommand(
                  supplierId: supplier,
                  base: persisted,
                  variantIds: original,
                ),
              );
              expect((await store.find(supplier))!.version, 2);
              final candidates = await getIt<SupplierOrderRepository>()
                  .watchCandidates()
                  .first;
              expect(
                candidates
                    .where((c) => c.supplierId == supplier)
                    .map((c) => c.variantId),
                original,
              );
              final db = getIt<AppDatabase>();
              final events =
                  await (db.select(db.events)..where(
                        (e) => e.eventType.equals(
                          SupplierOrderLayoutSavedPayload.eventType,
                        ),
                      ))
                      .get();
              expect(events, hasLength(2));
              expect(
                events.map((e) => e.deliveryStatus),
                everyElement(
                  mode == AppMode.standalone ? 'not_required' : 'pending',
                ),
              );
              final refs =
                  await (db.select(db.eventRefs)..where(
                        (ref) => ref.eventId.isIn(
                          events.map((e) => e.eventId).toList(),
                        ),
                      ))
                      .get();
              expect(refs.length, mode == AppMode.standalone ? 0 : 10);
              expect(
                await getIt<SyncCapabilityStore>().read(endpoint),
                knownCapabilities,
              );
            },
            createHttpClient: (_) {
              networkCalls++;
              throw StateError('Ordenar variantes no debe usar red.');
            },
          );
          expect(networkCalls, 0);
        },
      );
    }
  }
}
