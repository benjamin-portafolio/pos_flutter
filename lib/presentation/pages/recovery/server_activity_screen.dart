import '../../../application/device_names/device_names_resolver.dart';
import '../../device_names/administrative_device_names.dart';
import 'dart:convert';
import 'package:flutter/material.dart';
import '../../../application/config/app_config.dart';
import '../../../application/config/app_config_controller.dart';
import '../../../application/recovery/server_activity_client.dart';
import '../../../application/sync/sync_endpoint_config.dart';
import '../../../core/di/injection.dart';
import 'server_administration_access.dart';
import 'server_administration_session.dart';

class ServerActivityScreen extends StatefulWidget {
  const ServerActivityScreen({
    super.key,
    this.client,
    this.mode,
    this.initialDestination,
    this.session,
  });
  final ServerActivityClient? client;
  final AppMode? mode;
  final String? initialDestination;
  final ServerAdministrationSession? session;

  @override
  State<ServerActivityScreen> createState() => _ServerActivityScreenState();
}

class _ServerActivityScreenState extends State<ServerActivityScreen> {
  ServerActivityClient? _usedClient;
  late final AppMode _mode = widget.mode ?? getIt<AppConfigController>().mode;
  late final _destination = TextEditingController(
    text:
        widget.session?.destination ??
        widget.initialDestination ??
        (canAdministerServer(_mode) ? getIt<SyncEndpointConfig>().baseUrl : ''),
  );
  final _credential = TextEditingController();
  final _credentialFocus = FocusNode();
  Map<String, Object?>? _snapshot;
  final _events = <Map<String, Object?>>[];
  final _details = <String, Map<String, Object?>>{};
  final _detailErrors = <String, String>{};
  String? _next;
  String? _error;
  bool _busy = false;
  bool _obscure = true;
  int _revision = 0;

  ServerActivityClient get _client =>
      _usedClient ??= widget.client ?? getIt<ServerActivityClient>();

  @override
  void initState() {
    super.initState();
    if (widget.session != null && canAdministerServer(_mode)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _load();
      });
    }
  }

  @override
  void dispose() {
    _usedClient?.cancel();
    _destination.dispose();
    _credential.clear();
    _credential.dispose();
    _credentialFocus.dispose();
    super.dispose();
  }

  void _clear() {
    _revision++;
    _snapshot = null;
    _events.clear();
    _details.clear();
    _detailErrors.clear();
    _next = null;
    _error = null;
  }

  String _describe(Object e) => e is FormatException
      ? e.message
      : 'No se pudo consultar el historial. Verifica la conexión y vuelve a intentar.';

  Future<void> _load({bool older = false}) async {
    if (_busy || !canAdministerServer(_mode) || (older && _next == null)) {
      return;
    }
    setState(() {
      if (!older) _clear();
      _busy = true;
      _error = null;
    });
    try {
      final result = await _client.listEvents(
        mode: _mode,
        destination: _destination.text.trim(),
        credential: widget.session?.credential ?? _credential.text,
        snapshot: older ? _snapshot : null,
        before: older ? _next : null,
      );
      if (!mounted) return;
      setState(() {
        _snapshot = result;
        _events.addAll((result['events'] as List).cast<Map<String, Object?>>());
        _next = result['next_before'] as String?;
      });
    } catch (e) {
      if (mounted) setState(() => _error = _describe(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _loadDetail(String id) async {
    if (_busy || _snapshot == null || _details.containsKey(id)) return;
    setState(() {
      _busy = true;
      _detailErrors.remove(id);
    });
    try {
      final detail = await _client.eventDetails(
        mode: _mode,
        destination: _destination.text.trim(),
        credential: widget.session?.credential ?? _credential.text,
        snapshot: _snapshot!,
        eventId: id,
      );
      if (mounted) setState(() => _details[id] = detail);
    } catch (e) {
      if (mounted) setState(() => _detailErrors[id] = _describe(e));
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  String _date(Object? value) {
    final date = DateTime.parse(value as String).toLocal();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${two(date.day)}/${two(date.month)}/${date.year} ${two(date.hour)}:${two(date.minute)}:${two(date.second)}';
  }

  String _title(String type) {
    final words = type.replaceAll('_', ' ');
    return words.isEmpty
        ? 'Evento'
        : '${words[0].toUpperCase()}${words.substring(1)}';
  }

  String _status(Object? status) => switch (status) {
    'synced' => 'Aplicado',
    'pending' => 'Pendiente',
    'rejected' => 'Rechazado',
    'conflict' => 'En conflicto',
    _ => status.toString(),
  };

  @override
  Widget build(BuildContext context) {
    if (!canAdministerServer(_mode)) {
      return Scaffold(
        appBar: AppBar(title: const Text('Últimos cambios')),
        body: const Center(
          child: Text('Disponible en computadora y en modo servidor.'),
        ),
      );
    }
    return AdministrativeDeviceNames(
      snapshot: _snapshot,
      builder: (context, deviceName) => Scaffold(
        appBar: AppBar(title: const Text('Últimos cambios')),
        body: Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 1100),
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                Text(
                  'Actividad del sistema',
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                const Text(
                  'Eventos recibidos por el servidor, de mayor a menor secuencia. Las horas se muestran en la zona horaria de esta computadora.',
                ),
                const SizedBox(height: 24),
                if (widget.session != null)
                  Text('Servidor: ${widget.session!.destination}'),
                if (widget.session == null) ...[
                  TextField(
                    key: const ValueKey('activity_destination'),
                    controller: _destination,
                    readOnly: _busy,
                    keyboardType: TextInputType.url,
                    textInputAction: TextInputAction.next,
                    onSubmitted: (_) => _credentialFocus.requestFocus(),
                    onChanged: (_) => setState(_clear),
                    decoration: const InputDecoration(
                      labelText: 'URL del servidor',
                      border: OutlineInputBorder(),
                    ),
                  ),
                  const SizedBox(height: 16),
                  TextField(
                    key: const ValueKey('activity_password'),
                    controller: _credential,
                    focusNode: _credentialFocus,
                    readOnly: _busy,
                    obscureText: _obscure,
                    enableSuggestions: false,
                    autocorrect: false,
                    keyboardType: TextInputType.visiblePassword,
                    textInputAction: TextInputAction.done,
                    onChanged: (_) => setState(_clear),
                    onSubmitted: (_) => _load(),
                    decoration: InputDecoration(
                      labelText: 'Contraseña administrativa',
                      border: const OutlineInputBorder(),
                      helperText: 'La contraseña no se guarda en esta app.',
                      suffixIcon: IconButton(
                        tooltip: _obscure
                            ? 'Mostrar contraseña'
                            : 'Ocultar contraseña',
                        onPressed: _busy
                            ? null
                            : () {
                                setState(() => _obscure = !_obscure);
                                _credentialFocus.requestFocus();
                              },
                        icon: Icon(
                          _obscure
                              ? Icons.visibility_outlined
                              : Icons.visibility_off_outlined,
                        ),
                      ),
                    ),
                  ),
                ],
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.icon(
                    onPressed: _busy ? null : () => _load(),
                    icon: const Icon(Icons.refresh),
                    label: Text(
                      _snapshot == null ? 'Consultar cambios' : 'Actualizar',
                    ),
                  ),
                ),
                if (_busy)
                  const Padding(
                    padding: EdgeInsets.symmetric(vertical: 16),
                    child: LinearProgressIndicator(),
                  ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.symmetric(vertical: 16),
                    child: Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ),
                if (_snapshot != null) ...[
                  const SizedBox(height: 24),
                  if (_events.isEmpty)
                    const Text(
                      'Todavía no hay eventos registrados en este servidor.',
                    ),
                  ..._events.map((event) => _eventCard(event, deviceName)),
                  if (_next != null)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton(
                        onPressed: _busy ? null : () => _load(older: true),
                        child: const Text('Ver cambios anteriores'),
                      ),
                    ),
                  if (_events.isNotEmpty && _next == null)
                    const Text('Fin del historial disponible.'),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _eventCard(
    Map<String, Object?> event,
    String Function(String) deviceName,
  ) {
    final id = event['event_id'] as String;
    final deviceId = event['device_id'] as String;
    final deviceLabel = event['device_name'] is String
        ? DeviceNamesResolver.confirmedLabel(
            deviceId,
            event['device_name'] as String,
          )
        : deviceName(deviceId);
    final detail = _details[id];
    final error = _detailErrors[id];
    return Card(
      child: ExpansionTile(
        key: ValueKey('$_revision:$id'),
        onExpansionChanged: (open) {
          if (open) _loadDetail(id);
        },
        title: Text(_title(event['event_type'] as String)),
        subtitle: Text(
          'Recibido: ${_date(event['created_at_server'])}\n'
          'Usuario: ${event['user_id']} · Dispositivo: $deviceLabel\n'
          'Estado: ${_status(event['sync_status'])}',
        ),
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const Divider(),
                SelectableText(
                  'Realizado en el dispositivo: ${_date(event['created_at_local'])}\n'
                  'Recibido en el servidor: ${_date(event['created_at_server'])}\n'
                  'Recurso: ${event['aggregate_type']} · ${event['aggregate_id']}',
                ),
                if (event['rejection_reason'] != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 12),
                    child: SelectableText(
                      'Motivo: ${event['rejection_reason']}',
                    ),
                  ),
                const SizedBox(height: 12),
                Text(
                  'Datos registrados',
                  style: Theme.of(context).textTheme.titleMedium,
                ),
                const Text(
                  'Contenido del evento; puede incluir el estado completo y no solo los campos modificados.',
                ),
                if (detail != null)
                  detail['payload_omitted'] == true
                      ? const Text(
                          'El contenido supera el límite de visualización (1 MiB). Consulta el evento por su identificador en el servidor.',
                        )
                      : Padding(
                          padding: const EdgeInsets.symmetric(vertical: 12),
                          child: SelectableText(
                            const JsonEncoder.withIndent(
                              '  ',
                            ).convert(detail['payload']),
                            style: const TextStyle(fontFamily: 'monospace'),
                          ),
                        ),
                if (error != null)
                  Text(
                    error,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                if (detail == null)
                  TextButton(
                    onPressed: _busy ? null : () => _loadDetail(id),
                    child: Text(
                      error == null
                          ? 'Cargar datos del evento'
                          : 'Reintentar detalle',
                    ),
                  ),
                ExpansionTile(
                  title: const Text('Información técnica'),
                  children: [
                    Padding(
                      padding: const EdgeInsets.all(12),
                      child: SelectableText(
                        'Evento: $id\nTipo: ${event['event_type']}\nSecuencia del servidor: ${event['server_sequence']}',
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
