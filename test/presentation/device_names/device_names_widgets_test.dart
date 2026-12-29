import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/config/app_config_controller.dart';
import 'package:pos_flutter/application/device_names/device_names_runtime.dart';
import 'package:pos_flutter/application/device_names/device_names_response.dart';
import 'package:pos_flutter/application/device_names/device_names_service.dart';
import 'package:pos_flutter/application/device_names/contracts/device_scope.dart';
import 'package:pos_flutter/application/sync/models/sync_health_check.dart';
import 'package:pos_flutter/application/sync/sync_capability_store.dart';
import 'package:pos_flutter/application/sync/sync_endpoint_config.dart';
import 'package:pos_flutter/application/sync/sync_installation.dart';
import 'package:pos_flutter/application/sync/sync_network_gate.dart';
import 'package:pos_flutter/application/device_names/device_adoption_repository.dart';
import 'package:pos_flutter/application/device_names/device_profile_adoption.dart';
import 'package:pos_flutter/core/di/injection.dart';
import 'package:pos_flutter/presentation/pages/caja/cash_session_content.dart';
import 'package:pos_flutter/application/tickets/cash_cut_tickets.dart';
import '../../support/cash_cut_fixture.dart';
import 'package:pos_flutter/application/device_names/device_directory_repository.dart';
import 'package:pos_flutter/application/device_names/device_names_repository.dart';
import 'package:pos_flutter/application/device_names/device_names_state.dart';
import 'package:pos_flutter/application/device_names/contracts/device_profile.dart';
import 'package:pos_flutter/presentation/device_names/administrative_device_names.dart';
import 'package:pos_flutter/presentation/device_names/device_names_builder.dart';
import 'package:pos_flutter/application/device_names/device_names_resolver.dart';
import 'package:pos_flutter/presentation/device_names/this_device_screen.dart';
import '../../support/device_names/fixture.dart' as f;

class _Capabilities implements SyncCapabilityStore {
  @override
  Future<List<String>?> read(String endpoint) async => [];
  @override
  Future<void> write(String endpoint, List<String> values) async {}
}

class _Repository implements DeviceNamesRepository {
  DeviceNamesState? value;
  bool rejectWrites = false;
  @override
  String? recoveryProblem;
  @override
  Future<DeviceNamesState?> read() async => value;
  @override
  Future<DeviceNamesState> update(
    DeviceNamesState Function(DeviceNamesState?) change,
  ) async {
    if (rejectWrites) throw StateError('Persistence rejected');
    return value = change(value).withValues({
      'write_revision': value == null
          ? '1'
          : nextDeviceRevision(value!.writeRevision),
    });
  }
}

class _Directory implements DeviceDirectoryRepository {
  Completer<List<DeviceProfile>?>? delayedRead;
  final profiles = <String, List<DeviceProfile>>{};
  String key(DeviceScope scope) => jsonEncode(scope.toJson());
  @override
  Future<List<DeviceProfile>?> read(DeviceScope scope) async =>
      delayedRead == null ? profiles[key(scope)] : delayedRead!.future;
  @override
  Future<void> publish(
    DeviceScope scope,
    String revision,
    List<DeviceProfile> values,
  ) async {
    profiles[key(scope)] = values;
  }
}

class _Adoptions implements DeviceAdoptionRepository {
  DeviceProfileAdoption? value;
  @override
  Future<DeviceProfileAdoption?> read() async => value;
  @override
  Future<void> write(DeviceProfileAdoption adoption) async {
    value = adoption;
  }
}

void main() {
  late Directory dir;
  late DeviceNamesService service;
  late DeviceNamesResolver names;
  late _Directory directory;
  late _Repository repository;
  late _Adoptions adoptions;
  var adoptionState = 'pending';
  var peerAlias = 'Remoto';
  late AppConfigController config;
  late SyncEndpointConfig endpoint;
  late SyncInstallation installation;
  late SyncNetworkGate gate;
  late DeviceNamesRuntime runtime;
  late f.Transport transport;
  Completer<DeviceNamesResponse>? ack;
  var server = false;
  var lastRemoteAlias = 'Remoto';
  Map<String, Object?> binding({
    String device = f.effectiveId,
    String phase = 'active',
  }) => {
    'endpoint': endpoint.baseUrl,
    'phase': phase,
    'binding': {
      'device_id': device,
      'server_instance_id': f.scope.serverInstanceId,
      'generation_id': f.scope.generationId,
      'token': 'a' * 64,
    },
  };
  Future<void> health({
    bool capability = true,
    String registry = '11111111-1111-4111-8111-111111111111',
  }) => runtime.observeHealth(
    endpoint.baseUrl,
    endpoint.revision,
    SyncHealthCheck.fromResponse(
      statusCode: 200,
      body: jsonEncode({
        'status': 'ok',
        'server_mode': 'active',
        'recovery_enabled': false,
        'baseline_bootstrap_required': false,
        'server_instance_id': f.scope.serverInstanceId,
        'generation_id': f.scope.generationId,
        'capabilities': [if (capability) 'device_profiles_v1'],
        'device_registry': {
          'registry_id': registry,
          'status': 'ready',
          'contract_version': 1,
        },
      }),
    ),
  );
  Future<void> flush(WidgetTester tester) async {
    for (var i = 0; i < 5; i++) {
      await tester.pump();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 20)),
      );
    }
    await tester.pumpAndSettle();
  }

  Future<void> show(WidgetTester tester) async {
    await tester.pumpWidget(
      MaterialApp(
        home: ThisDeviceScreen(
          service: service,
          names: names,
          runtime: runtime,
        ),
      ),
    );
    await flush(tester);
  }

  Future<void> edit(WidgetTester tester, String value) async {
    await tester.tap(find.text('Editar nombre'));
    await tester.pumpAndSettle();
    await tester.enterText(find.byKey(const ValueKey('device_alias')), value);
  }

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('pos-s4-widgets-');
    server = false;
    ack = null;
    lastRemoteAlias = 'Remoto';
    peerAlias = 'Remoto';
    adoptionState = 'pending';
    adoptions = _Adoptions();
    config = AppConfigController(
      AppConfig.initial.copyWith(setupCompleted: true),
    );
    endpoint = SyncEndpointConfig(initialBaseUrl: 'http://localhost:1234');
    installation = SyncInstallation(null, persist: (_) async {});
    gate = SyncNetworkGate(isServerSync: () => config.config.isServerSync);
    repository = _Repository();
    service = DeviceNamesService(
      repository: repository,
      information: f.Information(),
      localDeviceId: f.localId,
      isServerSync: () => server,
    );
    directory = _Directory();
    transport = f.Transport((target, method, path, body) async {
      if (path.contains('/device-profile-adoptions')) {
        return DeviceNamesResponse(200, {
          'contract_version': 1,
          'request_id': adoptions.value!.requestId,
          'device_id': f.localId,
          'scope': f.scope.toJson(),
          'state': adoptionState,
          'expires_at': null,
        });
      }
      if (method == 'GET' && path.endsWith('/self')) {
        return DeviceNamesResponse(
          200,
          f.profile(alias: lastRemoteAlias).toJson(),
        );
      }
      if (method == 'PATCH') {
        if (ack != null) return ack!.future;
        lastRemoteAlias = body!['custom_name'] as String? ?? '';
        return f.ack(
          body,
          f.profile(alias: body['custom_name'] as String?, revision: '2'),
        );
      }
      return f.page([
        f.profile(alias: lastRemoteAlias),
        f.profile(id: 'other', alias: peerAlias, sequence: '2'),
      ]);
    });
    runtime = DeviceNamesRuntime(
      service: service,
      transport: transport,
      directory: directory,
      adoptions: adoptions,
      config: config,
      endpoint: endpoint,
      installation: installation,
      gate: gate,
      capabilities: _Capabilities(),
    );
    await runtime.initialize();
    names = DeviceNamesResolver(
      service: service,
      directory: directory,
      runtime: runtime,
    );
    await names.refresh();
  });
  tearDown(() async {
    names.dispose();
    await runtime.dispose();
    await service.dispose();
    await config.dispose();
    await dir.delete(recursive: true);
  });
  Future<void> enableServer() async {
    server = true;
    config.update(f.serverConfig());
    installation.value = binding();
    await health();
    await names.refresh();
  }

  testWidgets('standalone edits NFC, keeps ID and no remote work', (
    tester,
  ) async {
    await show(tester);
    await edit(tester, '  Cafe\u0301 👩‍💻  ');
    await tester.tap(find.text('Guardar'));
    await flush(tester);
    expect(find.text('Café 👩‍💻'), findsOneWidget);
    expect(find.text('Nombre local'), findsOneWidget);
    expect(transport.calls, isEmpty);
    expect(names.own!.deviceId, f.localId);
    expect(names.own!.state.intent, isNull);
  });
  testWidgets('cancel edits and reset draft without writes or requests', (
    tester,
  ) async {
    await tester.runAsync(() => service.personalize('Anterior'));
    await show(tester);
    final before = await tester.runAsync(service.read);
    await edit(tester, 'Descartar');
    await tester.tap(find.text('Usar nombre automático'));
    await tester.tap(find.text('Cancelar'));
    await tester.pumpAndSettle();
    expect(
      (await tester.runAsync(service.read))!.state.writeRevision,
      before!.state.writeRevision,
    );
    expect(find.text('Anterior'), findsOneWidget);
    expect(transport.calls, isEmpty);
  });
  testWidgets('reset persists only after Save and preserves identity', (
    tester,
  ) async {
    await tester.runAsync(() => service.personalize('Personalizado'));
    await show(tester);
    await edit(tester, 'Personalizado');
    await tester.tap(find.text('Usar nombre automático'));
    await tester.tap(find.text('Guardar'));
    await flush(tester);
    final own = await tester.runAsync(service.read);
    expect(own!.state.localAlias, isNull);
    expect(own.deviceId, f.localId);
    expect(find.text('Samsung Galaxy Tab A9'), findsOneWidget);
  });
  for (final invalid in ['a' * 81, 'Caja\u200b', 'Caja\u202e']) {
    testWidgets(
      'validation rejects ${invalid.runes.toList()} preserving text',
      (tester) async {
        await show(tester);
        final before = await tester.runAsync(service.read);
        await edit(tester, invalid);
        await tester.tap(find.text('Guardar'));
        await tester.pumpAndSettle();
        expect(find.byType(AlertDialog), findsOneWidget);
        expect(
          tester
              .widget<TextFormField>(find.byKey(const ValueKey('device_alias')))
              .controller!
              .text,
          invalid,
        );
        expect(
          (await tester.runAsync(service.read))!.state.writeRevision,
          before!.state.writeRevision,
        );
        expect(transport.calls, isEmpty);
      },
    );
  }
  testWidgets(
    '80 supplementary Unicode scalars accepted despite UTF16 length',
    (tester) async {
      await show(tester);
      await edit(tester, '😀' * 80);
      await tester.tap(find.text('Guardar'));
      await flush(tester);
      expect(
        (await tester.runAsync(service.read))!.state.localAlias,
        '😀' * 80,
      );
    },
  );
  testWidgets(
    'persistence rejection is not success and retry keeps typed text',
    (tester) async {
      await show(tester);
      await edit(tester, 'Conservar');
      repository.rejectWrites = true;
      await tester.tap(find.text('Guardar'));
      await flush(tester);
      expect(
        find.textContaining('No se pudo guardar en este dispositivo.'),
        findsOneWidget,
      );
      expect(find.byType(AlertDialog), findsOneWidget);
      expect(
        tester
            .widget<TextFormField>(find.byKey(const ValueKey('device_alias')))
            .controller!
            .text,
        'Conservar',
      );
      repository.rejectWrites = false;
      await tester.tap(find.text('Guardar'));
      await flush(tester);
      expect(find.text('Conservar'), findsOneWidget);
    },
  );
  testWidgets(
    'unconfirmed sync shows local alias and no invented sequence, no opening HTTP',
    (tester) async {
      server = true;
      config.update(f.serverConfig());
      await tester.runAsync(() => service.personalize('Offline'));
      await show(tester);
      expect(find.text('Pendiente de confirmar'), findsOneWidget);
      expect(find.textContaining('Consecutivo pendiente.'), findsOneWidget);
      expect(find.textContaining('#1'), findsNothing);
      expect(transport.calls, isEmpty);
    },
  );
  testWidgets(
    'ACK A keeps B pending; editing field survives reactive ACK then confirms B',
    (tester) async {
      await tester.runAsync(enableServer);
      await show(tester);
      ack = Completer<DeviceNamesResponse>();
      await edit(tester, 'A');
      await tester.tap(find.text('Guardar'));
      await flush(tester);
      final sent =
          transport.calls.lastWhere((call) => call['method'] == 'PATCH')['body']
              as Map<String, Object?>;
      await edit(tester, 'B');
      await tester.tap(find.text('Guardar'));
      await flush(tester);
      await edit(tester, 'Texto todavía sin guardar');
      await tester.runAsync(() async {
        ack!.complete(f.ack(sent, f.profile(alias: 'A', revision: '2')));
        // The next request remains blocked so B cannot be confirmed by ACK A.
        ack = Completer<DeviceNamesResponse>();
        await Future<void>.delayed(const Duration(milliseconds: 100));
      });
      await flush(tester);
      expect(names.own!.displayName, 'B');
      expect(names.own!.pending, isTrue);
      expect(
        tester
            .widget<TextFormField>(find.byKey(const ValueKey('device_alias')))
            .controller!
            .text,
        'Texto todavía sin guardar',
      );
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      final sentB =
          transport.calls.lastWhere((call) => call['method'] == 'PATCH')['body']
              as Map<String, Object?>;
      await tester.runAsync(() async {
        ack!.complete(f.ack(sentB, f.profile(alias: 'B', revision: '3')));
        ack = null;
        await Future<void>.delayed(const Duration(milliseconds: 20));
      });
      await flush(tester);
      expect(find.text('Confirmado'), findsOneWidget);
      expect(names.own!.displayName, 'B');
    },
  );
  testWidgets(
    'duplicates and unknown IDs remain distinct, reactive cache without row HTTP',
    (tester) async {
      await tester.runAsync(enableServer);
      final before = transport.calls.length;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: DeviceNamesBuilder(
              resolver: names,
              builder: (_, label) => Column(
                children: [
                  Text(label(f.effectiveId)),
                  Text(label('other')),
                  Text(label('historico')),
                ],
              ),
            ),
          ),
        ),
      );
      await flush(tester);
      expect(
        find.textContaining('Remoto (ID: effective-binding)'),
        findsOneWidget,
      );
      expect(find.textContaining('Remoto (ID: other)'), findsOneWidget);
      expect(find.text('historico'), findsOneWidget);
      await tester.runAsync(() => service.personalize('Nuevo'));
      await flush(tester);
      expect(
        find.textContaining('Nuevo (ID: effective-binding)'),
        findsOneWidget,
      );
      // The edit may publish, but merely building/rebuilding the rows never does.
      final afterEdit = transport.calls.length;
      await tester.pump();
      await tester.pump();
      expect(transport.calls.length, afterEdit);
      expect(before, greaterThan(0));
    },
  );
  testWidgets(
    'destination and identity changes invalidate names immediately; old response cannot restore them',
    (tester) async {
      await tester.runAsync(enableServer);
      await show(tester);
      expect(names.label('other'), contains('Remoto'));
      endpoint.updateFromInput('http://localhost:9999');
      expect(names.label('other'), 'other');
      await flush(tester);
      expect(names.own!.confirmedProfile, isNull);
      expect(find.textContaining('#1'), findsNothing);
      installation.value = binding(device: 'new-id', phase: 'needs_pull');
      await flush(tester);
      expect(names.own!.deviceId, 'new-id');
      expect(names.own!.confirmedProfile, isNull);
      expect(names.label('other'), 'other');
      final count = transport.calls.length;
      await tester.runAsync(health);
      expect(transport.calls.length, count);
    },
  );
  testWidgets(
    'unavailable capability and recoverable errors keep local choice visible',
    (tester) async {
      await tester.runAsync(enableServer);
      await tester.runAsync(() => health(capability: false));
      await tester.runAsync(
        () => service.update(
          (s) => s.withValues({'problem': 'invalid_profile_credential'}),
        ),
      );
      await show(tester);
      expect(find.textContaining('servidor no ofrece nombres'), findsOneWidget);
      expect(
        find.textContaining('La autorización del nombre falta o venció'),
        findsOneWidget,
      );
      expect(find.text('Remoto'), findsOneWidget);
      expect(find.text('Editar nombre'), findsOneWidget);
    },
  );
  testWidgets(
    'administrative scope never borrows local alias or other destination',
    (tester) async {
      await tester.runAsync(enableServer);
      Future<void> render(Map<String, Object?> snapshot) async {
        await tester.pumpWidget(
          MaterialApp(
            home: AdministrativeDeviceNames(
              directory: directory,
              snapshot: snapshot,
              builder: (_, label) => Text(label('other')),
            ),
          ),
        );
        await flush(tester);
      }

      await render({
        'server_instance_id': f.scope.serverInstanceId,
        'generation_id': f.scope.generationId,
        'device_names_scope': f.scope.toJson(),
      });
      expect(find.text('Remoto (ID: other)'), findsOneWidget);
      const foreign = DeviceScope(
        registryId: '77777777-7777-4777-8777-777777777777',
        serverInstanceId: '88888888-8888-4888-8888-888888888888',
        generationId: '99999999-9999-4999-8999-999999999999',
      );
      await render({
        'server_instance_id': foreign.serverInstanceId,
        'generation_id': foreign.generationId,
        'device_names_scope': foreign.toJson(),
      });
      expect(find.text('other'), findsOneWidget);
      await render({
        'server_instance_id': foreign.serverInstanceId,
        'generation_id': foreign.generationId,
        'device_names_scope': f.scope.toJson(),
      });
      expect(find.text('other'), findsOneWidget);
    },
  );
  testWidgets(
    'tablet text scaling and keyboard leave save/cancel reachable with long names',
    (tester) async {
      tester.view.physicalSize = const Size(800, 1000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      await tester.pumpWidget(
        MaterialApp(
          builder: (_, child) => MediaQuery(
            data: MediaQueryData(
              size: const Size(800, 1000),
              textScaler: const TextScaler.linear(1.8),
              viewInsets: const EdgeInsets.only(bottom: 300),
            ),
            child: child!,
          ),
          home: ThisDeviceScreen(
            service: service,
            names: names,
            runtime: runtime,
          ),
        ),
      );
      await flush(tester);
      await tester.ensureVisible(find.text('Editar nombre'));
      await edit(tester, 'Nombre muy largo ' * 5);
      await tester.ensureVisible(find.text('Guardar'));
      expect(tester.takeException(), isNull);
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
    },
  );
  testWidgets(
    'changed identity or destination keeps draft and refuses implicit save',
    (tester) async {
      await tester.runAsync(enableServer);
      await show(tester);
      await edit(tester, 'Conservar borrador');
      final revision = repository.value!.localRevision;
      endpoint.updateFromInput('http://localhost:9999');
      await flush(tester);
      await tester.tap(find.text('Guardar'));
      await flush(tester);
      expect(
        find.textContaining('Cambió el dispositivo o destino.'),
        findsOneWidget,
      );
      expect(
        tester
            .widget<TextFormField>(find.byKey(const ValueKey('device_alias')))
            .controller!
            .text,
        'Conservar borrador',
      );
      expect(repository.value!.localRevision, revision);
    },
  );

  testWidgets(
    'directory refresh updates already open rows without per-row requests',
    (tester) async {
      await tester.runAsync(enableServer);
      await tester.pumpWidget(
        MaterialApp(
          home: DeviceNamesBuilder(
            resolver: names,
            builder: (_, label) => Text(label('other')),
          ),
        ),
      );
      await flush(tester);
      expect(find.text('Remoto (ID: other)'), findsOneWidget);
      peerAlias = 'Otro alias';
      await tester.runAsync(health);
      await flush(tester);
      expect(find.text('Otro alias (ID: other)'), findsOneWidget);
    },
  );

  testWidgets(
    'cash reader and new cut document keep IDs and unchanged totals',
    (tester) async {
      await tester.runAsync(enableServer);
      final report = cutReport([
        cutSale('sale', [cutItem()]),
      ]);
      await tester.runAsync(
        () => directory.publish(f.scope, '2', [
          f.profile(id: 'terminal', alias: 'Caja legible'),
        ]),
      );
      await tester.runAsync(names.refresh);
      getIt.registerSingleton<DeviceNamesResolver>(names);
      addTearDown(
        () => getIt.unregister<DeviceNamesResolver>(disposingFunction: (_) {}),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: SingleChildScrollView(
              child: CashSessionContent(session: report.session),
            ),
          ),
        ),
      );
      await flush(tester);
      expect(
        find.text('Terminal: Caja legible (ID: terminal)'),
        findsOneWidget,
      );
      final old = CashCutTickets(report).summary;
      final resolved = CashCutTickets(report, deviceLabel: names.label).summary;
      expect(resolved.details.first, 'Terminal: Caja legible (ID: terminal)');
      expect(resolved.identifier, old.identifier);
      expect(resolved.totals, old.totals);
      expect(resolved.itemRows, old.itemRows);
      expect(report.session.deviceId, 'terminal');
      expect(
        CashCutTickets(report).summary.details.first,
        'Terminal: terminal',
      );
    },
  );

  testWidgets(
    'legacy request requires explicit verified action and exposes only public evidence',
    (tester) async {
      tester.view.physicalSize = const Size(1200, 1600);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      server = true;
      config.update(f.serverConfig());
      await tester.runAsync(health);
      await show(tester);
      await tester.tap(find.text('Autorización de instalación existente'));
      await flush(tester);
      expect(transport.calls, isEmpty);
      await tester.ensureVisible(find.text('Solicitar autorización'));
      await tester.tap(find.text('Solicitar autorización'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(adoptions.value, isNull);
      expect(transport.calls, isEmpty);
      await tester.tap(find.text('Solicitar autorización'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Verifiqué el destino; solicitar'));
      await flush(tester);
      expect(adoptions.value!.state, 'pending');
      expect(installation.value, isNull);
      await tester.tap(find.text('Autorización de instalación existente'));
      await flush(tester);
      final publicText = tester
          .widgetList<SelectableText>(find.byType(SelectableText))
          .map((t) => t.data ?? '')
          .join(' ');
      expect(publicText, contains('fingerprint'));
      expect(publicText, contains(f.localId));
      expect(publicText, isNot(contains(adoptions.value!.secret)));
      expect(publicText, isNot(contains('"secret"')));
      await tester.tap(find.text('Consultar solicitud'));
      await flush(tester);
      expect(transport.calls.map((c) => c['method']), ['POST', 'GET']);
      expect(
        transport.calls.every(
          (c) => (c['path'] as String).startsWith(
            '/sync/device-profile-adoptions',
          ),
        ),
        isTrue,
      );
      expect(runtime.currentTarget(), isNull);
    },
  );
  testWidgets(
    'late directory read from previous destination cannot restore stale names',
    (tester) async {
      await tester.runAsync(enableServer);
      await tester.pumpWidget(
        MaterialApp(
          home: DeviceNamesBuilder(
            resolver: names,
            builder: (_, label) => Text(label('other')),
          ),
        ),
      );
      await flush(tester);
      directory.delayedRead = Completer<List<DeviceProfile>?>();
      final oldRead = names.refresh();
      await tester.pump();
      endpoint.updateFromInput('http://localhost:9999');
      await flush(tester);
      expect(find.text('other'), findsOneWidget);
      directory.delayedRead!.complete([
        f.profile(id: 'other', alias: 'Destino anterior'),
      ]);
      await flush(tester);
      await oldRead;
      expect(find.text('other'), findsOneWidget);
      expect(find.textContaining('Destino anterior'), findsNothing);
    },
  );
}
