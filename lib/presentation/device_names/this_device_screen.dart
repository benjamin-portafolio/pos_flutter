import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../../application/device_names/contracts/validation.dart' as contract;
import '../../application/device_names/device_names_runtime.dart';
import '../../application/device_names/device_names_service.dart';
import '../../application/device_names/device_names_resolver.dart';
import 'legacy_device_adoption.dart';

class ThisDeviceScreen extends StatelessWidget {
  const ThisDeviceScreen({
    super.key,
    required this.service,
    required this.names,
    this.runtime,
  });
  final DeviceNamesService service;
  final DeviceNamesResolver names;
  final DeviceNamesRuntime? runtime;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Este dispositivo')),
    body: ListenableBuilder(
      listenable: names,
      builder: (context, _) {
        final own = names.own;
        if (own == null) {
          return Center(
            child: names.problem == null
                ? const CircularProgressIndicator()
                : Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(names.problem!),
                      TextButton(
                        onPressed: names.refresh,
                        child: const Text('Reintentar lectura'),
                      ),
                    ],
                  ),
          );
        }
        final automatic =
            own.confirmedProfile?.automaticName ?? own.state.suggestedName;
        final metadata = own.confirmedProfile?.metadata ?? own.state.metadata;
        final status = !own.serverSync
            ? 'Nombre local'
            : own.pending
            ? 'Pendiente de confirmar'
            : 'Confirmado';
        return Center(
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 850),
            child: ListView(
              padding: const EdgeInsets.all(24),
              children: [
                Text(
                  own.displayName,
                  style: Theme.of(context).textTheme.headlineSmall,
                ),
                const SizedBox(height: 8),
                Text(status, key: const ValueKey('device_name_status')),
                if (own.serverSync && own.confirmedProfile == null)
                  const Text(
                    'Consecutivo pendiente. El nombre local está disponible sin conexión.',
                  ),
                if (own.serverSync &&
                    own.pending &&
                    own.confirmedProfile != null)
                  Text(
                    'Último nombre confirmado: ${own.confirmedProfile!.displayName}',
                  ),
                const SizedBox(height: 24),
                SelectableText('Nombre automático: $automatic'),
                SelectableText(
                  'Modelo: ${metadata.modelCode ?? 'No disponible'}',
                ),
                if (metadata.manufacturer != null)
                  Text('Fabricante: ${metadata.manufacturer}'),
                const SizedBox(height: 16),
                SelectableText('ID: ${own.deviceId}'),
                Align(
                  alignment: Alignment.centerLeft,
                  child: TextButton.icon(
                    icon: const Icon(Icons.copy),
                    label: const Text('Copiar ID'),
                    onPressed: () async {
                      await Clipboard.setData(
                        ClipboardData(text: own.deviceId),
                      );
                      if (context.mounted) {
                        ScaffoldMessenger.of(context).showSnackBar(
                          const SnackBar(content: Text('ID copiado.')),
                        );
                      }
                    },
                  ),
                ),
                const SizedBox(height: 16),
                Align(
                  alignment: Alignment.centerLeft,
                  child: FilledButton.icon(
                    icon: const Icon(Icons.edit_outlined),
                    label: const Text('Editar nombre'),
                    onPressed: () => showDialog<void>(
                      context: context,
                      barrierDismissible: false,
                      builder: (_) => _NameEditor(
                        service: service,
                        initial: own.state.localAlias ?? '',
                        automatic: automatic,
                        contextKey: () =>
                            '${runtime?.viewIdentity ?? ''}:${names.own?.deviceId}',
                      ),
                    ),
                  ),
                ),
                if (own.problem != null) ...[
                  const SizedBox(height: 16),
                  Text(
                    deviceNameProblem(own.problem!),
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                ],
                if (own.serverSync && runtime != null) ...[
                  const SizedBox(height: 16),
                  Text(switch (runtime!.publicationStatus) {
                    'needs_pull' =>
                      'La publicación espera la descarga inicial y la activación.',
                    'paused' =>
                      'Publicación pausada. El nombre local se conserva.',
                    'offline' =>
                      'Sin verificación reciente del servidor. El nombre local se conserva.',
                    'authorization' =>
                      'Falta autorización para publicar el nombre de esta instalación.',
                    'unavailable' =>
                      'El servidor no ofrece nombres de dispositivos en este momento. Se conserva el nombre local.',
                    _ =>
                      own.pending
                          ? 'El cambio guardado espera confirmación del servidor.'
                          : 'El nombre está confirmado por el servidor.',
                  }),
                  if (own.pending && runtime!.publicationStatus == 'ready')
                    Align(
                      alignment: Alignment.centerLeft,
                      child: OutlinedButton(
                        onPressed: () async {
                          await runtime!.publisher.synchronize(
                            retryExplicitly: true,
                          );
                          await names.refresh();
                        },
                        child: const Text('Reintentar publicación'),
                      ),
                    ),
                  LegacyDeviceAdoption(runtime: runtime!),
                ],
              ],
            ),
          ),
        );
      },
    ),
  );
}

String deviceNameProblem(String code) => switch (code) {
  'local_alias_unrecoverable' =>
    'No se pudo recuperar el alias local. Vuelve a ingresarlo; la identidad se conserva.',
  'name_too_long' =>
    'El nombre admite hasta 80 caracteres Unicode después de normalizar.',
  'invalid_name' => 'El nombre contiene controles o caracteres no admitidos.',
  'binding_required' ||
  'invalid_binding' ||
  'profile_authorization_required' ||
  'invalid_profile_credential' =>
    'La autorización del nombre falta o venció. Conservamos la elección local; revisa la vinculación o solicita autorización supervisada.',
  'network' =>
    'No se pudo contactar al servidor. El nombre local se conserva; la publicación o el directorio se reintentarán.',
  'revision_conflict' =>
    'El nombre cambió en el servidor. Conservamos tu elección; revisa y reintenta.',
  'registry_unavailable' || 'incompatible_schema' || 'counter_exhausted' =>
    'El registro de nombres no está disponible. El nombre local se conserva sin confirmar un consecutivo.',
  'server_recovering' =>
    'El servidor está en recuperación. La publicación está pausada.',
  'unsupported_contract' => 'Se necesita una versión compatible del servidor.',
  _ =>
    'No se pudo confirmar el nombre ($code). La elección local se conserva; revisa y reintenta.',
};

class _NameEditor extends StatefulWidget {
  const _NameEditor({
    required this.service,
    required this.initial,
    required this.automatic,
    required this.contextKey,
  });
  final DeviceNamesService service;
  final String initial, automatic;
  final String Function() contextKey;
  @override
  State<_NameEditor> createState() => _NameEditorState();
}

class _NameEditorState extends State<_NameEditor> {
  late final _controller = TextEditingController(text: widget.initial);
  late final String _contextKey;
  @override
  void initState() {
    super.initState();
    _contextKey = widget.contextKey();
  }

  final _form = GlobalKey<FormState>();
  bool _saving = false;
  String? _error;
  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_saving || !_form.currentState!.validate()) return;
    if (_contextKey != widget.contextKey()) {
      setState(
        () => _error =
            'Cambió el dispositivo o destino. Conserva este texto y vuelve a abrir el ajuste antes de guardar.',
      );
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (contract.alias(_controller.text) == null) {
        await widget.service.reset();
      } else {
        await widget.service.personalize(_controller.text);
      }
      if (mounted) Navigator.pop(context);
    } catch (_) {
      if (mounted) {
        setState(
          () => _error =
              'No se pudo guardar en este dispositivo. El texto se conserva; vuelve a intentar.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: AlertDialog(
      title: const Text('Nombre de este dispositivo'),
      content: SizedBox(
        width: 520,
        child: SingleChildScrollView(
          child: Form(
            key: _form,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextFormField(
                  key: const ValueKey('device_alias'),
                  controller: _controller,
                  autofocus: true,
                  readOnly: _saving,
                  textCapitalization: TextCapitalization.sentences,
                  textInputAction: TextInputAction.done,
                  onFieldSubmitted: (_) => _save(),
                  decoration: const InputDecoration(
                    labelText: 'Alias',
                    helperText:
                        'Hasta 80 caracteres Unicode. Vacío usa el nombre automático.',
                    helperMaxLines: 3,
                    errorMaxLines: 3,
                  ),
                  validator: (value) {
                    try {
                      contract.alias(value);
                      return null;
                    } on contract.ContractError catch (error) {
                      return deviceNameProblem(error.code);
                    }
                  },
                ),
                const SizedBox(height: 16),
                Text('Automático: ${widget.automatic}'),
                TextButton(
                  onPressed: _saving
                      ? null
                      : () {
                          _form.currentState!.reset();
                          _controller.clear();
                        },
                  child: const Text('Usar nombre automático'),
                ),
                const Text('La elección se aplica al guardar.'),
                if (_error != null)
                  Text(
                    _error!,
                    style: TextStyle(
                      color: Theme.of(context).colorScheme.error,
                    ),
                  ),
                if (_saving) const LinearProgressIndicator(),
              ],
            ),
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _saving ? null : () => Navigator.pop(context),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _saving ? null : _save,
          child: const Text('Guardar'),
        ),
      ],
    ),
  );
}
