import 'package:flutter/material.dart';

import '../../../application/reports/reports_access_service.dart';

class ReportsAccessSettingsScreen extends StatefulWidget {
  const ReportsAccessSettingsScreen({required this.service, super.key});

  final ReportsAccessService service;

  @override
  State<ReportsAccessSettingsScreen> createState() =>
      _ReportsAccessSettingsScreenState();
}

class _ReportsAccessSettingsScreenState
    extends State<ReportsAccessSettingsScreen> {
  final _form = GlobalKey<FormState>();
  final _current = TextEditingController();
  final _password = TextEditingController();
  final _confirmation = TextEditingController();
  bool? _enabled;
  bool _saving = false;
  bool _loadError = false;
  String? _error;

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void dispose() {
    for (final field in [_current, _password, _confirmation]) {
      field.clear();
      field.dispose();
    }
    super.dispose();
  }

  Future<void> _load() async {
    setState(() => _loadError = false);
    try {
      final enabled = await widget.service.isEnabled();
      if (mounted) setState(() => _enabled = enabled);
    } catch (_) {
      if (mounted) setState(() => _loadError = true);
    }
  }

  Future<void> _save({bool remove = false}) async {
    if (_saving) return;
    if (remove) {
      if (_current.text.isEmpty) {
        setState(() => _error = 'Escribe la contraseña actual.');
        return;
      }
    } else if (!_form.currentState!.validate()) {
      return;
    }
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      if (remove) {
        await widget.service.removePassword(_current.text);
      } else {
        await widget.service.setPassword(
          _password.text,
          currentPassword: _current.text,
        );
      }
      if (!mounted) return;
      _form.currentState?.reset();
      for (final field in [_current, _password, _confirmation]) {
        field.clear();
      }
      setState(() => _enabled = !remove);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            remove
                ? 'Contraseña de Informes quitada.'
                : 'Contraseña de Informes guardada.',
          ),
        ),
      );
    } on ArgumentError catch (error) {
      if (mounted) setState(() => _error = error.message.toString());
    } catch (_) {
      if (mounted) {
        setState(
          () => _error = 'No se pudo guardar el cambio. Intenta de nuevo.',
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Widget _field(
    String label,
    String key,
    TextEditingController controller,
    String? Function(String?) validator,
  ) => Padding(
    padding: const EdgeInsets.only(bottom: 16),
    child: TextFormField(
      key: ValueKey(key),
      controller: controller,
      enabled: !_saving,
      obscureText: true,
      autocorrect: false,
      enableSuggestions: false,
      keyboardType: TextInputType.visiblePassword,
      decoration: InputDecoration(
        labelText: label,
        border: const OutlineInputBorder(),
      ),
      validator: validator,
    ),
  );

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_saving,
    child: Scaffold(
      appBar: AppBar(title: const Text('Contraseña de Informes')),
      body: _loadError
          ? Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('No se pudo leer la protección de Informes.'),
                  TextButton(onPressed: _load, child: const Text('Reintentar')),
                ],
              ),
            )
          : _enabled == null
          ? const Center(child: CircularProgressIndicator())
          : Form(
              key: _form,
              child: ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  Text(
                    _enabled!
                        ? 'Protección activada'
                        : 'Protección desactivada',
                    style: Theme.of(context).textTheme.titleMedium,
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Solo en este dispositivo. La contraseña se solicita cada vez que entras a la pestaña Informes.',
                  ),
                  const SizedBox(height: 20),
                  if (_enabled!)
                    _field(
                      'Contraseña actual',
                      'reports_current_password',
                      _current,
                      (value) => value == null || value.isEmpty
                          ? 'Escribe la contraseña actual.'
                          : null,
                    ),
                  _field(
                    'Nueva contraseña',
                    'reports_new_password',
                    _password,
                    (value) => value == null || value.trim().isEmpty
                        ? 'Escribe una contraseña.'
                        : null,
                  ),
                  _field(
                    'Confirmar contraseña',
                    'reports_confirm_password',
                    _confirmation,
                    (value) => value != _password.text
                        ? 'Las contraseñas no coinciden.'
                        : null,
                  ),
                  if (_error != null)
                    Padding(
                      padding: const EdgeInsets.only(bottom: 16),
                      child: Text(
                        _error!,
                        style: TextStyle(
                          color: Theme.of(context).colorScheme.error,
                        ),
                      ),
                    ),
                  FilledButton(
                    onPressed: _saving ? null : () => _save(),
                    child: Text(
                      _saving
                          ? 'Guardando…'
                          : _enabled!
                          ? 'Cambiar contraseña'
                          : 'Poner contraseña',
                    ),
                  ),
                  if (_enabled!)
                    TextButton(
                      onPressed: _saving ? null : () => _save(remove: true),
                      child: const Text('Quitar contraseña'),
                    ),
                ],
              ),
            ),
    ),
  );
}
