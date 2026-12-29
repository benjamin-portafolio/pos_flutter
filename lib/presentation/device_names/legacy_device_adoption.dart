import 'dart:convert';
import 'package:flutter/material.dart';
import '../../application/device_names/device_names_runtime.dart';

/// Explicit operator entry to the S3 support flow; only public evidence is shown.
class LegacyDeviceAdoption extends StatefulWidget {
  const LegacyDeviceAdoption({super.key, required this.runtime});
  final DeviceNamesRuntime runtime;
  @override
  State<LegacyDeviceAdoption> createState() => _LegacyDeviceAdoptionState();
}

class _LegacyDeviceAdoptionState extends State<LegacyDeviceAdoption> {
  Map<String, Object?>? _evidence;
  String? _error;
  bool _busy = false;
  late final _initialEvidence = widget.runtime.legacyAdoptionEvidence();
  Future<void> _act({bool check = false, bool renew = false}) async {
    if (_busy) return;
    final runtime = widget.runtime;
    final scope = runtime.legacyScope;
    if (scope == null) return;
    final identity = runtime.viewIdentity;
    if (!check) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (context) => AlertDialog(
          title: const Text('Solicitar autorización de nombre'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text('Servidor: ${runtime.endpoint.baseUrl}'),
                SelectableText(
                  'Registro: ${scope.registryId}\nServidor: ${scope.serverInstanceId}\nGeneración: ${scope.generationId}',
                ),
                const Text(
                  'Verifica este destino con el administrador. La solicitud requiere aprobación explícita del ID y la huella en la administración existente. Conserva los datos y la identidad actuales.',
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(context, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(context, true),
              child: const Text('Verifiqué el destino; solicitar'),
            ),
          ],
        ),
      );
      if (confirmed != true || !mounted || runtime.viewIdentity != identity) {
        return;
      }
    }
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      final evidence = check
          ? await runtime.checkLegacyAdoption()
          : await runtime.requestLegacyAdoption(scope, renew: renew);
      if (mounted && runtime.viewIdentity == identity) {
        setState(() => _evidence = evidence);
      }
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'No se pudo confirmar la solicitud. Conservamos la evidencia local; verifica conexión, destino y autorización antes de reintentar.',
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final runtime = widget.runtime;
    if (runtime.installation.value != null) return const SizedBox.shrink();
    return FutureBuilder<Map<String, Object?>?>(
      future: _initialEvidence,
      builder: (context, snapshot) {
        final candidate = _evidence ?? snapshot.data;
        final scope = runtime.legacyScope;
        // Evidence from another destination is never presented as the current request.
        final evidence =
            scope != null &&
                jsonEncode(candidate?['scope']) == jsonEncode(scope.toJson()) &&
                candidate?['device_id'] == runtime.service.localDeviceId
            ? candidate
            : null;
        return ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('Autorización de instalación existente'),
          subtitle: const Text(
            'Solicitud supervisada para publicar solo el nombre.',
          ),
          children: [
            if (scope == null)
              const Text(
                'Se necesita un destino compatible y verificado por la sincronización habitual antes de solicitar autorización.',
              ),
            if (evidence != null)
              SelectableText(
                const JsonEncoder.withIndent('  ').convert(evidence),
              ),
            if (_error != null)
              Text(
                _error!,
                style: TextStyle(color: Theme.of(context).colorScheme.error),
              ),
            if (_busy) const LinearProgressIndicator(),
            Wrap(
              spacing: 12,
              runSpacing: 8,
              children: [
                OutlinedButton(
                  onPressed: _busy || scope == null ? null : () => _act(),
                  child: const Text('Solicitar autorización'),
                ),
                if (evidence != null) ...[
                  TextButton(
                    onPressed: _busy || scope == null
                        ? null
                        : () => _act(check: true),
                    child: const Text('Consultar solicitud'),
                  ),
                  TextButton(
                    onPressed: _busy || scope == null
                        ? null
                        : () => _act(renew: true),
                    child: const Text('Solicitar renovación supervisada'),
                  ),
                ],
              ],
            ),
          ],
        );
      },
    );
  }
}
