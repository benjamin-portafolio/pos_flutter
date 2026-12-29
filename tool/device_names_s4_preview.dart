// Isolated native S4 review. Never opens the POS database or its support folder.
// flutter run -d macos --no-pub -t tool/device_names_s4_preview.dart
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/config/app_config_controller.dart';
import 'package:pos_flutter/application/device_names/device_names_runtime.dart';
import 'package:pos_flutter/application/device_names/device_names_service.dart';
import 'package:pos_flutter/application/device_names/device_names_transport.dart';
import 'package:pos_flutter/application/device_names/device_names_response.dart';
import 'package:pos_flutter/application/device_names/device_names_target.dart';
import 'package:pos_flutter/application/sync/sync_capability_store.dart';
import 'package:pos_flutter/application/sync/sync_endpoint_config.dart';
import 'package:pos_flutter/application/sync/sync_installation.dart';
import 'package:pos_flutter/application/sync/sync_network_gate.dart';
import 'package:pos_flutter/data/device_names/plugin_device_information.dart';
import 'package:pos_flutter/data/local/device_names/file_device_names_repository.dart';
import 'package:pos_flutter/data/local/device_names/file_device_directory_repository.dart';
import 'package:pos_flutter/data/local/device_names/file_device_adoption_repository.dart';
import 'package:pos_flutter/application/device_names/device_names_resolver.dart';
import 'package:pos_flutter/presentation/device_names/this_device_screen.dart';

class _Offline implements DeviceNamesTransport {
  @override
  Future<DeviceNamesResponse> send(
    DeviceNamesTarget target,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async => throw StateError('Native preview forbids HTTP');
  @override
  void close() {}
}

class _Capabilities implements SyncCapabilityStore {
  @override
  Future<List<String>?> read(String endpoint) async => [];
  @override
  Future<void> write(String endpoint, List<String> values) async {}
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  final directory = Directory(
    '${Directory.current.path}/.dart_tool/device-names-s4-native',
  );
  await directory.create(recursive: true);
  final config = AppConfigController(
    AppConfig.initial.copyWith(setupCompleted: true),
  );
  final service = DeviceNamesService(
    repository: FileDeviceNamesRepository(directory),
    information: PluginDeviceInformation(),
    localDeviceId: 's4-native-isolated-device',
    isServerSync: () => config.config.isServerSync,
  );
  final cache = FileDeviceDirectoryRepository(directory);
  final runtime = DeviceNamesRuntime(
    service: service,
    transport: _Offline(),
    directory: cache,
    adoptions: FileDeviceAdoptionRepository(directory),
    config: config,
    endpoint: SyncEndpointConfig(initialBaseUrl: 'http://127.0.0.1:1'),
    installation: SyncInstallation(null, persist: (_) async {}),
    gate: SyncNetworkGate(isServerSync: () => config.config.isServerSync),
    capabilities: _Capabilities(),
  );
  await runtime.initialize();
  final names = DeviceNamesResolver(
    service: service,
    directory: cache,
    runtime: runtime,
  );
  await names.refresh();
  final own = await service.read();
  debugPrint(
    'S4_NATIVE path=${directory.path} id=${own.deviceId} name=${own.displayName} platform=${own.state.metadata.platform} model=${own.state.metadata.modelCode}',
  );
  runApp(
    _Preview(service: service, runtime: runtime, names: names, config: config),
  );
}

class _Preview extends StatefulWidget {
  const _Preview({
    required this.service,
    required this.runtime,
    required this.names,
    required this.config,
  });
  final DeviceNamesService service;
  final DeviceNamesRuntime runtime;
  final DeviceNamesResolver names;
  final AppConfigController config;
  @override
  State<_Preview> createState() => _PreviewState();
}

class _PreviewState extends State<_Preview> {
  bool sync = false, tablet = false, large = false;
  @override
  Widget build(BuildContext context) => MaterialApp(
    debugShowCheckedModeBanner: false,
    builder: (context, child) => MediaQuery(
      data: MediaQuery.of(
        context,
      ).copyWith(textScaler: TextScaler.linear(large ? 1.6 : 1)),
      child: child!,
    ),
    home: Scaffold(
      body: Column(
        children: [
          SafeArea(
            bottom: false,
            child: Wrap(
              spacing: 12,
              children: [
                TextButton(
                  onPressed: () {
                    setState(() => tablet = !tablet);
                  },
                  child: Text(tablet ? 'Vista tablet 800' : 'Vista escritorio'),
                ),
                TextButton(
                  onPressed: () {
                    setState(() => large = !large);
                  },
                  child: Text(large ? 'Texto 160%' : 'Texto 100%'),
                ),
                TextButton(
                  onPressed: () async {
                    setState(() => sync = !sync);
                    widget.config.update(
                      widget.config.config.copyWith(
                        mode: sync ? AppMode.serverSync : AppMode.standalone,
                      ),
                    );
                    await widget.names.refresh();
                  },
                  child: Text(sync ? 'Servidor sin red' : 'Standalone sin red'),
                ),
              ],
            ),
          ),
          Expanded(
            child: Center(
              child: SizedBox(
                width: tablet ? 800 : double.infinity,
                child: ThisDeviceScreen(
                  service: widget.service,
                  names: widget.names,
                  runtime: widget.runtime,
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
