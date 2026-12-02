import 'package:flutter/material.dart';

import '../../../application/config/app_config.dart';
import '../../../application/recovery/recovery_admin_client.dart';
import 'server_administration_session.dart';

class ServerAdministrationLogin extends StatefulWidget {
  const ServerAdministrationLogin({
    super.key,
    required this.client,
    required this.mode,
    required this.initialDestination,
    required this.onAuthenticated,
  });

  final RecoveryAdminClient client;
  final AppMode mode;
  final String initialDestination;
  final ValueChanged<ServerAdministrationSession> onAuthenticated;

  @override
  State<ServerAdministrationLogin> createState() =>
      _ServerAdministrationLoginState();
}

class _ServerAdministrationLoginState extends State<ServerAdministrationLogin> {
  late final _destination = TextEditingController(
    text: widget.initialDestination,
  );
  final _password = TextEditingController();
  final _passwordFocus = FocusNode(debugLabel: 'Contraseña administrativa');
  bool _busy = false;
  bool _obscure = true;
  String? _error;

  @override
  void dispose() {
    widget.client.cancel();
    _destination.dispose();
    _passwordFocus.dispose();
    _password.clear();
    _password.dispose();
    super.dispose();
  }

  Future<void> _login() async {
    if (_busy) return;
    final session = ServerAdministrationSession(
      destination: _destination.text.trim(),
      credential: _password.text,
    );
    setState(() {
      _busy = true;
      _error = null;
    });
    try {
      await widget.client.inspect(
        mode: widget.mode,
        destination: session.destination,
        credential: session.credential,
      );
      if (!mounted) return;
      _password.clear();
      widget.onAuthenticated(session);
    } catch (e) {
      if (mounted) {
        setState(() {
          _error = e is FormatException
              ? e.message
              : 'No se pudo acceder. Verifica la conexión y vuelve a intentar.';
        });
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) => Center(
    child: ConstrainedBox(
      constraints: const BoxConstraints(maxWidth: 600),
      child: ListView(
        shrinkWrap: true,
        padding: const EdgeInsets.all(24),
        children: [
          Text(
            'Acceder a la administración',
            style: Theme.of(context).textTheme.headlineSmall,
          ),
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey('server_admin_destination'),
            controller: _destination,
            readOnly: _busy,
            keyboardType: TextInputType.url,
            textInputAction: TextInputAction.next,
            onSubmitted: (_) => _passwordFocus.requestFocus(),
            decoration: const InputDecoration(
              labelText: 'URL del servidor de destino',
              border: OutlineInputBorder(),
            ),
          ),
          const SizedBox(height: 16),
          TextField(
            key: const ValueKey('server_admin_password'),
            controller: _password,
            focusNode: _passwordFocus,
            readOnly: _busy,
            obscureText: _obscure,
            enableSuggestions: false,
            autocorrect: false,
            keyboardType: TextInputType.visiblePassword,
            textInputAction: TextInputAction.done,
            onSubmitted: (_) => _login(),
            decoration: InputDecoration(
              labelText: 'Contraseña administrativa',
              border: const OutlineInputBorder(),
              helperText:
                  'El acceso se conserva hasta salir del panel o cerrar sesión.',
              suffixIcon: IconButton(
                tooltip: _obscure ? 'Mostrar contraseña' : 'Ocultar contraseña',
                onPressed: _busy
                    ? null
                    : () {
                        setState(() => _obscure = !_obscure);
                        _passwordFocus.requestFocus();
                      },
                icon: Icon(
                  _obscure
                      ? Icons.visibility_outlined
                      : Icons.visibility_off_outlined,
                ),
              ),
            ),
          ),
          const SizedBox(height: 16),
          FilledButton(
            onPressed: _busy ? null : _login,
            child: const Text('Acceder'),
          ),
          if (_busy) const LinearProgressIndicator(),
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
