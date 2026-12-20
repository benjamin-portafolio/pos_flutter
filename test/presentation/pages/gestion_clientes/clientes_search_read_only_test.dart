import 'dart:io';

import 'package:drift/native.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/commands/clientes/cliente_command_service.dart';
import 'package:pos_flutter/application/commands/clientes/crear_cliente_command.dart';
import 'package:pos_flutter/application/commands/local_command_context.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/config/app_config_controller.dart';
import 'package:pos_flutter/application/sync/event_processor.dart';
import 'package:pos_flutter/application/sync/handlers/cliente_event_handler.dart';
import 'package:pos_flutter/application/sync/payloads/cliente_creado_payload.dart';
import 'package:pos_flutter/core/di/injection.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/drift/drift_cliente_projection_store.dart';
import 'package:pos_flutter/data/local/drift/drift_local_event_store.dart';
import 'package:pos_flutter/data/repositories/cliente_repository_impl.dart';
import 'package:pos_flutter/data/repositories/cliente_resumen_repository_impl.dart';
import 'package:pos_flutter/presentation/pages/gestion_clientes/cliente_picker_screen.dart';
import 'package:pos_flutter/presentation/pages/gestion_clientes/clientes_screen.dart';

void main() {
  for (final mode in AppMode.values) {
    testWidgets(
      'buscar/limpiar no escribe ni inicia HTTP en ${mode.storageValue}',
      (tester) async {
        final db = AppDatabase.forTesting(NativeDatabase.memory());
        final config = AppConfigController(
          AppConfig.initial.copyWith(mode: mode),
        );
        getIt.registerSingleton<AppConfigController>(config);
        addTearDown(() => getIt.reset());
        addTearDown(config.dispose);
        addTearDown(() => tester.runAsync(db.close));
        final projection = DriftClienteProjectionStore(db.clienteDao);
        final handler = ClienteEventHandler(projection);
        final commands = ClienteCommandService(
          clienteProjectionStore: projection,
          commandContext: const LocalCommandContext(
            deviceId: 'test',
            userId: 'test',
          ),
          eventStore: DriftLocalEventStore(
            db: db,
            eventDao: db.eventDao,
            eventRefDao: db.eventRefDao,
            appConfigController: config,
            eventProcessor: EventProcessor(
              handlers: {ClienteCreadoPayload.eventType: handler.apply},
            ),
          ),
        );
        await tester.runAsync(
          () => commands.crearCliente(
            const CrearClienteCommand(
              nombre: 'José Álvarez',
              telefono: '+52 (55) 0000-0103',
            ),
          ),
        );
        final before = await tester.runAsync(() => _contents(db));
        final clientes = ClienteRepositoryImpl(db.clienteDao);
        var networkAttempts = 0;
        await HttpOverrides.runZoned(
          () async {
            await tester.pumpWidget(
              MaterialApp(
                home: ClientesScreen(
                  repository: clientes,
                  resumenRepository: ClienteResumenRepositoryImpl(db),
                  commandService: commands,
                ),
              ),
            );
            await _settle(tester);
            expect(find.text('José Álvarez'), findsOneWidget);
            final search = find.byKey(const Key('clientes_search_field'));
            await tester.enterText(search, '5500000103');
            await _settle(tester);
            expect(find.text('José Álvarez'), findsOneWidget);
            expect(find.text('+52 (55) 0000-0103'), findsOneWidget);
            await tester.tap(find.text('Clientes con adeudo'));
            await tester.pumpAndSettle();
            await tester.tap(find.byKey(const Key('clientes_search_clear')));
            await tester.pumpAndSettle();
            expect(find.text('No hay clientes con adeudo.'), findsOneWidget);
            expect(await tester.runAsync(() => _contents(db)), before);

            await tester.pumpWidget(
              MaterialApp(home: ClientePickerScreen(repository: clientes)),
            );
            await _settle(tester);
            for (final query in ['0103', '+()-', 'jose', '']) {
              await tester.enterText(find.byType(TextField), query);
              await tester.pumpAndSettle();
              expect(
                find.text('José Álvarez'),
                query == '+()-' ? findsNothing : findsOneWidget,
              );
            }
            expect(await tester.runAsync(() => _contents(db)), before);
            await tester.pumpWidget(const SizedBox.shrink());
            await tester.pumpAndSettle();
          },
          createHttpClient: (_) {
            networkAttempts++;
            throw StateError('La búsqueda no debe iniciar HTTP');
          },
        );
        expect(networkAttempts, 0);
      },
    );
  }
}

Future<void> _settle(WidgetTester tester) async {
  await tester.runAsync(
    () => Future<void>.delayed(const Duration(milliseconds: 30)),
  );
  await tester.pumpAndSettle();
}

Future<Map<String, Object?>> _contents(AppDatabase db) async => {
  for (final table in db.allTables)
    table.actualTableName:
        (await db
                .customSelect(
                  'SELECT * FROM "${table.actualTableName}" ORDER BY rowid',
                )
                .get())
            .map((row) => row.data)
            .toList(),
};
