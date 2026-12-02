import 'package:flutter/material.dart';

import '../../../application/reports/reports_access_service.dart';

Future<bool> requestReportsAccess(
  BuildContext context,
  ReportsAccessService service,
) async {
  try {
    if (!await service.isEnabled()) return true;
    if (!context.mounted) return false;
    return await showDialog<bool>(
          context: context,
          barrierDismissible: false,
          builder: (_) => ReportsPasswordDialog(service: service),
        ) ??
        false;
  } catch (_) {
    if (context.mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text(
            'No se pudo leer la protección de Informes. Intenta de nuevo.',
          ),
        ),
      );
    }
    return false;
  }
}

class ReportsPasswordDialog extends StatefulWidget {
  const ReportsPasswordDialog({required this.service, super.key});

  final ReportsAccessService service;

  @override
  State<ReportsPasswordDialog> createState() => _ReportsPasswordDialogState();
}

class _ReportsPasswordDialogState extends State<ReportsPasswordDialog> {
  final _password = TextEditingController();
  bool _working = false;
  String? _error;

  @override
  void dispose() {
    _password.clear();
    _password.dispose();
    super.dispose();
  }

  Future<void> _submit() async {
    if (_working) return;
    if (_password.text.isEmpty) {
      setState(() => _error = 'Escribe la contraseña.');
      return;
    }
    setState(() {
      _working = true;
      _error = null;
    });
    try {
      final allowed = await widget.service.verifyPassword(_password.text);
      if (!mounted) return;
      if (allowed) {
        Navigator.of(context).pop(true);
      } else {
        _password.clear();
        setState(() => _error = 'Contraseña incorrecta.');
      }
    } catch (_) {
      if (mounted) {
        setState(
          () =>
              _error = 'No se pudo verificar la contraseña. Intenta de nuevo.',
        );
      }
    } finally {
      if (mounted) setState(() => _working = false);
    }
  }

  @override
  Widget build(BuildContext context) => PopScope(
    canPop: !_working,
    child: AlertDialog(
      title: const Text('Acceso a Informes'),
      content: SizedBox(
        width: 360,
        child: TextField(
          key: const ValueKey('reports_access_password'),
          controller: _password,
          autofocus: true,
          enabled: !_working,
          obscureText: true,
          autocorrect: false,
          enableSuggestions: false,
          keyboardType: TextInputType.visiblePassword,
          textInputAction: TextInputAction.done,
          decoration: InputDecoration(
            labelText: 'Contraseña',
            errorText: _error,
          ),
          onSubmitted: (_) => _submit(),
        ),
      ),
      actions: [
        TextButton(
          onPressed: _working ? null : () => Navigator.of(context).pop(false),
          child: const Text('Cancelar'),
        ),
        FilledButton(
          onPressed: _working ? null : _submit,
          child: Text(_working ? 'Verificando…' : 'Entrar'),
        ),
      ],
    ),
  );
}
