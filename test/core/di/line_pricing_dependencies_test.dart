import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/commands/local_command_context.dart';
import 'package:pos_flutter/application/commands/ventas/cambiar_precio_linea_venta_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/precio_linea_venta_borrador_command_service.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/config/app_config_controller.dart';
import 'package:pos_flutter/application/sync/sync_capability_store.dart';
import 'package:pos_flutter/application/sync/sync_endpoint_config.dart';
import 'package:pos_flutter/core/di/injection.dart';
import 'package:pos_flutter/data/local/config/app_config_file_store.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import '../../support/line_pricing_harness.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  for (final mode in AppMode.values) {
    test(
      'DI pública usa ajuste persistido, contención y refs correctas en ${mode.name}',
      () async {
        final dir = await Directory.systemTemp.createTemp('line-price-di-');
        final messenger =
            TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
        messenger.setMockMethodCallHandler(
          const MethodChannel('plugins.flutter.io/path_provider'),
          (_) async => dir.path,
        );
        addTearDown(() async {
          await getIt<AppConfigController>().dispose();
          await getIt<AppDatabase>().close();
          await getIt.reset();
          messenger.setMockMethodCallHandler(
            const MethodChannel('plugins.flutter.io/path_provider'),
            null,
          );
          await dir.delete(recursive: true);
        });
        var network = 0;
        await HttpOverrides.runZoned(
          () async {
            final config = AppConfig.initial.copyWith(
              mode: mode,
              setupCompleted: true,
              cashEnabled: false,
            );
            await AppConfigFileStore().saveConfig(config);
            await setupDependencyInjection();
            final controller = getIt<AppConfigController>();
            final context = getIt<LocalCommandContext>();
            final db = getIt<AppDatabase>();
            final seed = LinePricingHarness(mode, database: db);
            addTearDown(seed.config.dispose);
            await seed.catalog();
            await seed.seed(user: context.userId, device: context.deviceId);
            final draft = (await db.saleDao.findById(seed.saleId))!;
            final service = getIt<PrecioLineaVentaBorradorCommandService>();
            final intent = service.preparar(
              CambiarPrecioLineaVentaBorradorCommand(
                operationId: pricingId(810),
                saleId: draft.id,
                saleItemId: seed.itemId,
                expectedVersion: draft.version,
                expectedDraftEventId: draft.lastEventId!,
                expectedTotalMinor: draft.totalMinor,
                expectedPriceSelection: 'inherit',
                action: 'set_manual',
                unitPriceMinor: 920,
              ),
            );
            await expectLater(
              service.cambiarPrecioLinea(intent),
              throwsStateError,
            );
            final endpoint = getIt<SyncEndpointConfig>().baseUrl;
            if (mode == AppMode.serverSync) {
              await getIt<SyncCapabilityStore>().write(endpoint, [
                'offer_pricing_v2',
                'line_pricing_v1',
              ]);
            } else {
              await startConfiguredRuntimeServices(config);
            }
            final enabled = controller.config.copyWith(
              linePriceEditingEnabled: true,
              linePricingReadersEndpoint: mode == AppMode.serverSync
                  ? endpoint
                  : null,
            );
            await AppConfigFileStore().saveConfig(enabled);
            controller.update(enabled);
            final result = await service.cambiarPrecioLinea(intent);
            expect(result.applied, isTrue);
            final event = (await db.eventDao.obtenerEventoPorId(
              intent.command.operationId,
            ))!;
            expect(event.deliveryStatus, 'not_required');
            final refs = await db.eventRefDao.obtenerReferenciasPorEventos([
              event.eventId,
            ]);
            expect(refs.length, mode == AppMode.standalone ? 0 : 2);
            controller.update(
              controller.config.copyWith(linePriceEditingEnabled: false),
            );
            expect(
              (await service.cambiarPrecioLinea(intent)).toJson(),
              result.toJson(),
            );
            expect(
              (await db.saleDao.items(draft.id)).single.snapshot.unitPriceMinor,
              920,
            );
            if (mode == AppMode.standalone) {
              await stopConfiguredRuntimeServices(config);
            }
            expect(network, 0);
          },
          createHttpClient: (_) {
            network++;
            throw StateError('No red durante edición');
          },
        );
      },
    );
  }
}
