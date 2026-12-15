import '../../../application/recovery/recovery_operation_monitor.dart';
import 'recovery_progress_view.dart';
import 'dart:typed_data';
import 'package:share_plus/share_plus.dart';
import 'dart:convert';
import 'server_administration_access.dart';
import 'server_device_enrollment_screen.dart';
import '../../app/app_restart_scope.dart';
import 'package:flutter/material.dart';
import '../../../application/config/app_config.dart';
import '../../../application/recovery/recovery_cancellation.dart';
import '../../../application/recovery/recovery_destination_inspector.dart';
import '../../../application/recovery/recovery_readiness_service.dart';

/// Acceso de preparación: no presenta publicación/vinculación como disponibles
/// mientras sus dependencias S4 y la sustitución coordinada no estén completas.
class RecoveryReadinessScreen extends StatefulWidget {
  const RecoveryReadinessScreen({
    required this.mode,
    required this.service,
    required this.inspector,
    this.shareDiagnostic,
    super.key,
  });
  final AppMode mode;
  final RecoveryReadinessService service;
  final RecoveryDestinationInspector inspector;
  final Future<ShareResult> Function(ShareParams)? shareDiagnostic;

  @override
  State<RecoveryReadinessScreen> createState() =>
      _RecoveryReadinessScreenState();
}

class _RecoveryReadinessScreenState extends State<RecoveryReadinessScreen> {
  final _destination = TextEditingController();
  bool _confirmBinding = false;
  bool _binding = false;
  final _cancellation = RecoveryCancellation();
  Map<String, Object?>? _source;
  Map<String, Object?>? _target;
  Map<String, Object?>? _package;
  Map<String, Object?>? _attempt;
  List<Map<String, Object?>> _history = [];
  bool _confirmPublication = false;
  bool _confirmPreserve = false;

  @override
  void initState() {
    super.initState();
    _restore();
  }

  Future<void> _restore() async {
    try {
      final attempt = await widget.service.attempt(),
          package = await widget.service.prepared();
      final history = await widget.service.history();
      if (mounted) {
        setState(() {
          _attempt = attempt;
          if (attempt != null) {
            _destination.text = attempt['destination'] as String;
          }
          _package = package;
          _history = history;
        });
        if (widget.mode == AppMode.serverSync &&
            (attempt?['pending_operation'] as Map?)?['status'] == 'running') {
          await _transfer();
        }
      }
    } catch (_) {
      if (mounted) {
        setState(() => _error = 'No se pudo leer el intento conservado.');
      }
    }
  }

  String _statusLabel(Map attempt) {
    final pending = attempt['pending_operation'] as Map?;
    if (pending?['status'] == 'running') {
      return pending?['kind'] == 'finalize'
          ? 'Publicación en curso'
          : 'Validación en curso';
    }
    return const {
          'prepared': 'Paquete preparado',
          'receiving': 'Recibiendo datos',
          'validating': 'Validando datos',
          'ready_to_commit': 'Listo para publicar',
          'failed_validation': 'Validación rechazada',
          'completed': 'Recuperación publicada',
          'aborted': 'Intento abortado',
        }[attempt['state']] ??
        'Consultando el estado';
  }

  String? _error;
  String? _checkedDestination;
  bool _busy = false;

  @override
  void dispose() {
    _cancellation.cancel();
    widget.inspector.cancel();
    _destination.dispose();
    super.dispose();
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await action();
    } on FormatException catch (error) {
      if (mounted) setState(() => _error = error.message);
    } on StateError catch (error) {
      if (mounted) setState(() => _error = error.message.toString());
    } on RecoveryOperationUnconfirmed {
      if (mounted) setState(() => _confirmPublication = false);
      // The progress card explains an uncertain result without a false error.
    } on RecoveryCancelled {
      // Leaving stops local polling; the remote operation may continue.
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'No se pudo completar la comprobación. Los datos de origen se conservan.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _diagnose() => _run(() async {
    setState(() => _source = null);
    final report = await widget.service.diagnose(widget.mode, _cancellation);
    if (mounted) setState(() => _source = report);
  });

  Future<void> _exportDiagnostic(BuildContext buttonContext) => _run(() async {
    final source = _source;
    if (source == null) return;
    final box = buttonContext.findRenderObject() as RenderBox;
    await (widget.shareDiagnostic ?? SharePlus.instance.share)(
      ShareParams(
        files: [
          XFile.fromData(
            Uint8List.fromList(
              utf8.encode(const JsonEncoder.withIndent('  ').convert(source)),
            ),
            mimeType: 'application/json',
          ),
        ],
        fileNameOverrides: ['diagnostico-recuperacion.json'],
        title: 'Exportar diagnóstico de recuperación',
        sharePositionOrigin: box.localToGlobal(Offset.zero) & box.size,
        downloadFallbackEnabled: false,
      ),
    );
  });

  Future<void> _prepare() => _run(() async {
    final source = _source;
    if (source == null) return;
    final package = await widget.service.preparePackage(
      source,
      widget.mode,
      _cancellation,
    );
    if (mounted) setState(() => _package = package);
  });
  Future<void> _transfer({bool publish = false, bool abort = false}) =>
      _run(() async {
        if (_attempt == null) {
          final target = _target,
              package = _package,
              destination = _checkedDestination;
          if (target == null || package == null || destination == null) {
            throw const FormatException(
              'Prepara el paquete y comprueba el destino.',
            );
          }
          final attempt = await widget.service.beginTransfer(
            package,
            target,
            destination,
            target['token'] as String,
            widget.mode,
          );
          if (mounted) setState(() => _attempt = attempt);
        }
        final attempt = await widget.service.transfer(
          _cancellation,
          publish: publish,
          abort: abort,
          onProgress: (value) {
            if (mounted) setState(() => _attempt = value);
          },
        );
        if (mounted) {
          setState(() {
            _attempt = attempt;
            _confirmPublication = false;
          });
        }
      });

  Future<void> _relocate() => _run(() async {
    await widget.service.relocateDestination(
      _destination.text.trim(),
      widget.mode,
    );
    await _restore();
    if (mounted) {
      setState(() {
        _confirmPublication = false;
        _confirmBinding = false;
      });
    }
  });

  Future<void> _archive({bool preserve = false}) => _run(() async {
    if (preserve) {
      await widget.service.preserveAttempt();
    } else {
      await widget.service.archiveAttempt();
    }
    if (mounted) {
      setState(() {
        _attempt = null;
        _confirmPreserve = false;
        _confirmPublication = false;
        _confirmBinding = false;
        _package = null;
        _source = null;
        _target = null;
      });
    }
    await _restore();
  });
  Future<void> _reopen(String key) => _run(() async {
    await widget.service.reopenAttempt(key);
    await _restore();
  });

  Future<void> _bind() => _run(() async {
    setState(() => _binding = true);
    try {
      await widget.service.bindSource();
    } finally {
      if (mounted) setState(() => _binding = false);
    }
    if (mounted) await AppRestartScope.restart(context);
  });

  Future<void> _inspect() => _run(() async {
    setState(() {
      _target = null;
      _checkedDestination = null;
    });
    final input = _destination.text.trim();
    final uri = Uri.tryParse(input);
    if (uri == null) throw const FormatException('Ingresa una URL completa.');
    final package = _package;
    if (package == null) throw StateError('Prepara el paquete del corte.');
    final report = await widget.service.authorizeDestination(
      uri,
      package,
      widget.mode,
    );
    if (mounted) {
      setState(() {
        _target = report;
        _checkedDestination = input;
      });
    }
  });

  @override
  Widget build(BuildContext context) {
    final source = _package ?? _source;
    // El manifiesto toma su identidad de origen de este mismo corte.
    final packageCut = _package?['cut'] as Map?;
    final packageSource = packageCut?['source'] as Map?;
    final sourceDeviceId = packageSource?['device_id'];
    final diagnostic = source?['diagnostic'] as Map?;
    final cut = source?['cut'] as Map?;
    final target = _target;
    return PopScope(
      canPop: !_binding,
      child: Scaffold(
        appBar: AppBar(title: const Text('Recuperar servidor')),
        body: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            const Text(
              'Recuperar servidor desde este dispositivo',
              style: TextStyle(fontSize: 20),
            ),
            const SizedBox(height: 12),
            const Text(
              'Revisa el corte y el destino antes de publicar. Puedes salir y '
              'reanudar el mismo intento; el origen y sus cambios se conservan.',
            ),
            const SizedBox(height: 12),
            Text(
              widget.mode == AppMode.standalone
                  ? 'Modo local: solo diagnóstico local. No se contactará ningún servidor.'
                  : 'La sincronización habitual permanece pausada mientras esta pantalla está abierta.',
            ),
            const SizedBox(height: 20),
            FilledButton.icon(
              onPressed: _busy || _package != null || _attempt != null
                  ? null
                  : _diagnose,
              icon: const Icon(Icons.fact_check_outlined),
              label: const Text('Diagnosticar origen'),
            ),
            if (source != null) ...[
              const SizedBox(height: 12),
              Text('Fecha del corte: ${cut?['cut_at']}'),
              Text('Captura conservada en: ${source['snapshot_path']}'),
              Text(
                diagnostic?['admissible'] == true
                    ? 'Origen admisible para preparar un paquete. No acredita aceptación del destino.'
                    : 'Origen bloqueado: ${diagnostic?['blocking_count']} comprobaciones no satisfechas.',
              ),
              for (final issue
                  in (diagnostic?['blockers'] as List? ?? const []))
                SelectableText(
                  [
                    '• ${_reason((issue as Map)['code'].toString())}',
                    if (issue['path'] != null) 'Referencia: ${issue['path']}',
                    if (issue['details'] != null)
                      const JsonEncoder.withIndent(
                        '  ',
                      ).convert(issue['details']),
                  ].join('\n'),
                ),
              if (_source != null)
                Builder(
                  builder: (buttonContext) => OutlinedButton.icon(
                    onPressed: _busy
                        ? null
                        : () => _exportDiagnostic(buttonContext),
                    icon: const Icon(Icons.ios_share),
                    label: const Text('Exportar diagnóstico'),
                  ),
                ),
              for (final warning
                  in (diagnostic?['warnings'] as List? ?? const []))
                Text('Advertencia: ${_reason(warning.toString())}'),
              const Text(
                'Se excluyen borradores, cotizaciones, preferencias y diarios locales. '
                'Los datos SQLite excluidos se conservan en la captura; las preferencias '
                'externas permanecen en la instalación. No se garantiza recuperar '
                'operaciones que nunca llegaron a este dispositivo.',
              ),
              ExpansionTile(
                title: const Text('Alcance disponible en el corte'),
                children: [
                  for (final entry
                      in (diagnostic?['counts'] as Map? ?? const {}).entries)
                    ListTile(
                      dense: true,
                      title: Text(entry.key.toString()),
                      trailing: Text('${entry.value}'),
                    ),
                ],
              ),
            ],
            if (widget.mode == AppMode.serverSync &&
                diagnostic?['admissible'] == true &&
                _package == null)
              OutlinedButton(
                onPressed: _busy ? null : _prepare,
                child: const Text('Preparar paquete del corte'),
              ),
            if (_package != null) ...[
              Text('Paquete: ${_package!['package_id']}'),
              SelectableText('Digest: ${_package!['manifest_digest']}'),
              if (sourceDeviceId is String && sourceDeviceId.isNotEmpty)
                SelectableText('ID del dispositivo de origen: $sourceDeviceId'),
              Text('Conservado en: ${_package!['package_path']}'),
            ],
            if (widget.mode == AppMode.serverSync &&
                _package != null &&
                _attempt == null) ...[
              const SizedBox(height: 20),
              const Text('Servidor destino'),
              TextField(
                controller: _destination,
                enabled: !_busy,
                keyboardType: TextInputType.url,
                onChanged: (_) => setState(() {
                  _target = null;
                  _checkedDestination = null;
                }),
                decoration: const InputDecoration(
                  labelText: 'URL del destino (HTTPS o HTTP local)',
                  helperText: 'HTTP local habilitado: conexión sin cifrar.',
                ),
              ),
              const SizedBox(height: 12),
              OutlinedButton(
                onPressed: _busy ? null : _inspect,
                child: const Text('Comprobar destino'),
              ),
              if (target?['status'] == 'pending')
                Text(
                  'Aprobación pendiente. Solicitud: ${target?['request_id']}. Vuelve a comprobar tras la aprobación.',
                ),
              if (target?['status'] == 'rejected')
                const Text('El administrador rechazó esta solicitud.'),
              if (target?['status'] == 'disabled')
                const Text('La recuperación está deshabilitada en el destino.'),
              if (target?['status'] == 'approved' && target != null) ...[
                Text('Destino comprobado: $_checkedDestination'),
                Text('Identidad: ${target['server_instance_id']}'),
                Text('Generación: ${target['generation_id']}'),
                Text(
                  target['eligible'] == true
                      ? 'Elegible en esta consulta; aún no está reservado.'
                      : 'Destino bloqueado.',
                ),
                for (final reason in (target['reasons'] as List))
                  Text('• ${_reason(reason.toString())}'),
                if (target['commercial_recovery_complete'] != true)
                  const Text(
                    'El destino no admite todavía recuperar todo el negocio: ventas, caja e inventario.',
                  ),
                const Text(
                  'La secuencia 0 no demuestra que un servidor esté vacío. '
                  'Esta comprobación no modifica el endpoint habitual ni inicia una recuperación.',
                ),
              ],
            ],
            if (widget.mode == AppMode.serverSync &&
                _attempt == null &&
                _package != null &&
                _target?['eligible'] == true &&
                _target?['commercial_recovery_complete'] == true)
              FilledButton(
                onPressed: _busy ? null : () => _transfer(),
                child: const Text('Transferir y validar paquete'),
              ),
            if (_attempt != null) ...[
              Text('Destino del intento: ${_attempt!['destination']}'),
              if (widget.mode == AppMode.serverSync)
                ExpansionTile(
                  title: const Text('Cambiar dirección del mismo servidor'),
                  children: [
                    const Text(
                      'Si cambió la IP o la red, se verificará la identidad '
                      'y la autorización del intento antes de guardar. '
                      'Se conserva la sesión y el avance; esto no cambia el servidor habitual.',
                    ),
                    TextField(
                      controller: _destination,
                      enabled: !_busy,
                      keyboardType: TextInputType.url,
                      decoration: const InputDecoration(
                        labelText: 'Nueva URL del intento',
                      ),
                    ),
                    OutlinedButton(
                      onPressed: _busy ? null : _relocate,
                      child: const Text(
                        'Verificar y actualizar dirección del intento',
                      ),
                    ),
                  ],
                ),
              Text('Generación del intento: ${_attempt!['generation_id']}'),
              Text('Estado: ${_statusLabel(_attempt!)}'),
              if (_attempt!['pending_operation'] case final Map pending)
                RecoveryProgressView(
                  pending: pending,
                  operation:
                      (_attempt!['progress'] as Map?)?['operation'] as Map?,
                ),
              Text(
                'Lotes confirmados: ${_attempt!['received_chunks'] ?? 0} / ${_attempt!['total_chunks'] ?? '?'}',
              ),
              Text(
                'Sesión: ${_attempt!['recovery_id'] ?? 'inicio pendiente de respuesta'}',
              ),
              ExpansionTile(
                title: const Text('Diagnóstico y resultado del intento'),
                children: [
                  SelectableText(
                    const JsonEncoder.withIndent('  ').convert(
                      (_attempt!['progress'] as Map?)?['diagnostic'] ??
                          (_attempt!['progress'] as Map?)?['receipt'] ??
                          'Aún sin resultado remoto',
                    ),
                  ),
                ],
              ),
              if (!['completed', 'aborted'].contains(_attempt!['state'])) ...[
                OutlinedButton(
                  onPressed: _busy ? null : () => _transfer(),
                  child: const Text('Consultar y reanudar intento'),
                ),
                OutlinedButton(
                  onPressed: _busy ? null : () => _transfer(abort: true),
                  child: const Text('Abortar antes de publicar'),
                ),
                ExpansionTile(
                  title: const Text('Recuperar en otro servidor'),
                  children: [
                    const Text(
                      'Conserva este intento en el historial para preparar otro destino. '
                      'No aborta la sesión remota ni cambia la vinculación actual. '
                      'El nuevo servidor requiere su propia comprobación y aprobación.',
                    ),
                    CheckboxListTile(
                      value: _confirmPreserve,
                      onChanged: _busy
                          ? null
                          : (value) => setState(
                              () => _confirmPreserve = value ?? false,
                            ),
                      title: const Text(
                        'Confirmo conservar el intento sin abortarlo y preparar otro destino.',
                      ),
                    ),
                    OutlinedButton(
                      onPressed: _busy || !_confirmPreserve
                          ? null
                          : () => _archive(preserve: true),
                      child: const Text(
                        'Conservar intento y preparar otro destino',
                      ),
                    ),
                  ],
                ),
              ],
              if (_attempt!['state'] == 'ready_to_commit' &&
                  (_attempt!['pending_operation'] as Map?)?['status'] !=
                      'running') ...[
                CheckboxListTile(
                  value: _confirmPublication,
                  onChanged: _busy
                      ? null
                      : (value) => setState(
                          () => _confirmPublication = value ?? false,
                        ),
                  title: const Text(
                    'Revisé el corte, las exclusiones, el diagnóstico y este destino. Confirmo publicar.',
                  ),
                ),
                FilledButton(
                  onPressed: _busy || !_confirmPublication
                      ? null
                      : () => _transfer(publish: true),
                  child: const Text('Publicar recuperación'),
                ),
              ],
              if (['completed', 'aborted'].contains(_attempt!['state']))
                OutlinedButton(
                  onPressed: _busy ? null : _archive,
                  child: const Text('Archivar intento conservando evidencia'),
                ),
              if (_attempt!['state'] == 'completed') ...[
                if (canAdministerServer(widget.mode))
                  OutlinedButton.icon(
                    icon: const Icon(Icons.devices),
                    label: const Text('Permitir conectar otros dispositivos'),
                    onPressed: _busy
                        ? null
                        : () => Navigator.of(context).push<void>(
                            MaterialPageRoute(
                              builder: (_) => ServerDeviceEnrollmentScreen(
                                mode: widget.mode,
                                initialDestination:
                                    _attempt!['destination'] as String,
                              ),
                            ),
                          ),
                  ),
                CheckboxListTile(
                  value: _confirmBinding,
                  onChanged: _busy
                      ? null
                      : (value) =>
                            setState(() => _confirmBinding = value ?? false),
                  title: const Text(
                    'Confirmo sustituir esta base por el baseline validado, conservando el respaldo. Si cambió después del corte, se bloqueará la sustitución.',
                  ),
                ),
                FilledButton(
                  onPressed: _busy || !_confirmBinding ? null : _bind,
                  child: const Text('Vincular este origen y reabrir'),
                ),
              ],
            ],
            if (_history.isNotEmpty)
              ExpansionTile(
                title: const Text('Historial de intentos conservados'),
                children: [
                  for (final entry in _history)
                    ListTile(
                      title: Text(
                        '${entry['state']} · ${entry['destination']}',
                      ),
                      subtitle: Text('${entry['package_id']}'),
                      trailing: TextButton(
                        onPressed: _busy || _attempt != null
                            ? null
                            : () => _reopen(entry['key'] as String),
                        child: const Text('Reabrir'),
                      ),
                    ),
                ],
              ),
            if (_busy)
              const Padding(
                padding: EdgeInsets.all(16),
                child: LinearProgressIndicator(),
              ),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
          ],
        ),
      ),
    );
  }

  String _reason(String code) => switch (code) {
    'pending' => 'Hay eventos pendientes de entrega.',
    'application_failed' => 'Hay eventos con fallo de aplicación.',
    'unresolved_incident' => 'Hay conflictos o incidentes sin resolver.',
    'incompatible_event_contract' => 'Hay eventos con un formato incompatible.',
    'projection_sequence_mismatch' =>
      'La secuencia del registro local no coincide con la de su evento.',
    'unaccredited_dependency' =>
      'Falta evidencia confirmada de una dependencia.',
    'shared_not_required' => 'Hay eventos compartidos sin entrega acreditada.',
    'destination_not_empty' => 'El destino ya contiene datos.',
    'active_recovery' =>
      'Ya existe una recuperación activa. Debe consultarse ese intento.',
    'incompatible_schema' => 'El esquema del destino no es compatible.',
    'standalone_not_supported' =>
      'Los datos de modo local no se convierten a sincronización.',
    'legacy_generation_unknown' =>
      'Se desconoce la generación del servidor de origen.',
    'global_server_completeness_unknown' =>
      'No se puede acreditar la totalidad del servidor perdido.',
    'no_full_pull_known' => 'No consta una descarga completa anterior.',
    'full_pull_date_unknown' =>
      'Se desconoce la fecha de la última descarga completa.',
    _ => code,
  };
}
