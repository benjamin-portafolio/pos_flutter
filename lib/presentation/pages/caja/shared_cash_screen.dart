import '../../device_names/device_names_builder.dart';
import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../../../application/commands/caja/caja_command_service.dart';
import '../../../application/commands/caja/cerrar_caja_command.dart';
import '../../../domain/caja/cash_session.dart';
import '../../../domain/repositories/cash_repository.dart';
import 'cash_form_screen.dart';
import 'cash_session_content.dart';
import 'cash_money.dart';

/// Administrative actions require a server; counts and end-of-operations work offline.
class SharedCashScreen extends StatefulWidget {
  const SharedCashScreen({
    super.key,
    required this.commands,
    required this.repository,
  });
  final CajaCommandService commands;
  final CashRepository repository;
  @override
  State<SharedCashScreen> createState() => _SharedCashScreenState();
}

class _SharedCashScreenState extends State<SharedCashScreen> {
  bool _busy = false;
  late final _sessions = widget.repository.watchSessions();
  String get device => widget.commands.context.deviceId;
  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
      if (mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(const SnackBar(content: Text('Operación guardada.')));
      }
    } catch (error) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              error is StateError
                  ? error.message
                  : 'No se pudo completar: $error',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _open() async {
    final name = await _textDialog(
      'Nuevo cajón compartido',
      'Nombre del cajón',
    );
    if (name == null || !mounted) return;
    final id = const Uuid().v4();
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => CashFormScreen(
          notice:
              'Varios dispositivos depositarán en este mismo cajón. El fondo se registra una sola vez. Abrir requiere conexión.',
          onSave: (amount, notes) => widget.commands.abrirCompartida(
            sessionId: id,
            name: name,
            openingMinor: amount,
          ),
        ),
      ),
    );
  }

  Future<String?> _textDialog(String title, String label) async {
    final controller = TextEditingController();
    try {
      return await showDialog<String>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: Text(title),
          content: TextField(
            controller: controller,
            autofocus: true,
            maxLength: 100,
            decoration: InputDecoration(labelText: label),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () {
                if (controller.text.trim().isNotEmpty) {
                  Navigator.pop(ctx, controller.text.trim());
                }
              },
              child: const Text('Continuar'),
            ),
          ],
        ),
      );
    } finally {
      controller.dispose();
    }
  }

  Future<void> _count(CashSession s) async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => DeviceNamesBuilder(
          builder: (context, deviceName) => CashFormScreen(
            expectedMinor: s.expectedMinor,
            notice:
                'Corte provisional. Se terminarán las operaciones de esta terminal. Falta confirmar a: ${s.shared!.unconfirmed.map(deviceName).join(', ')}. Los demás pueden tener ventas sin enviar o seguir operando sin conocer este cierre. La información corresponde a la última sincronización recibida; el esperado y la diferencia pueden cambiar.',
            saveLabel: 'Guardar corte provisional',
            onSave: (amount, notes) async {
              await widget.commands.proponerCorte(
                CerrarCajaCommand(
                  sessionId: s.id,
                  countedMinor: amount,
                  notes: notes,
                ),
              );
            },
          ),
        ),
      ),
    );
  }

  Future<void> _finalize(CashSession s, String proposal) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: const Text('Conciliar este conteo'),
        content: const Text(
          'Se conservará el conteo físico seleccionado y se verificará la entrega completa de todos los participantes en el servidor.',
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: const Text('Cancelar'),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            child: const Text('Conciliar'),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _run(
        () => widget.commands.finalizarCompartida(
          sessionId: s.id,
          proposalId: proposal,
        ),
      );
    }
  }

  Future<void> _exception(CashSession s, String proposal) async {
    final reason = TextEditingController(), password = TextEditingController();
    try {
      final ok = await showDialog<bool>(
        context: context,
        builder: (ctx) => AlertDialog(
          title: const Text('Finalizar con excepción'),
          content: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Text(
                  'No será un corte conciliado completo. Sin confirmar: ${s.shared!.unconfirmed.join(', ')}. Los movimientos recibidos después seguirán asociados a esta sesión y se mostrarán por separado.',
                ),
                TextField(
                  controller: reason,
                  maxLength: 500,
                  decoration: const InputDecoration(
                    labelText: 'Motivo obligatorio',
                  ),
                ),
                TextField(
                  controller: password,
                  obscureText: true,
                  decoration: const InputDecoration(
                    labelText: 'Contraseña de administrador',
                  ),
                ),
              ],
            ),
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(ctx, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () {
                if (reason.text.trim().isNotEmpty && password.text.isNotEmpty) {
                  Navigator.pop(ctx, true);
                }
              },
              child: const Text('Finalizar con excepción'),
            ),
          ],
        ),
      );
      if (ok == true) {
        await _run(
          () => widget.commands.finalizarCompartida(
            sessionId: s.id,
            proposalId: proposal,
            exceptionReason: reason.text,
            adminPassword: password.text,
          ),
        );
      }
    } finally {
      reason.dispose();
      password.dispose();
    }
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Cajas compartidas'),
      actions: [
        IconButton(
          tooltip: 'Sincronizar participantes y operaciones',
          onPressed: _busy
              ? null
              : () => _run(widget.commands.actualizarCompartidas),
          icon: const Icon(Icons.sync),
        ),
      ],
    ),
    body: StreamBuilder<List<CashSession>>(
      stream: _sessions,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(
            child: Text('No se pudieron consultar las cajas.'),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final all = snapshot.data!;
        final occupied = all.any(
          (s) =>
              s.participates(device) &&
              (!s.isClosed ||
                  (s.shared != null &&
                      !s.shared!.finishes.containsKey(device))),
        );
        return ListView(
          padding: const EdgeInsets.all(20),
          children: [
            const Text(
              'Usa una caja compartida cuando todos depositan en el mismo cajón. Si cada terminal conserva su efectivo, usa cajas individuales.',
            ),
            FilledButton.icon(
              onPressed: _busy || occupied ? null : () => _run(_open),
              icon: const Icon(Icons.add),
              label: const Text('Abrir caja compartida'),
            ),
            for (final s in all.where((s) => s.shared != null))
              Card(
                child: Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.stretch,
                    children: [
                      Text(
                        s.shared!.name,
                        style: Theme.of(context).textTheme.titleLarge,
                      ),
                      CashSessionContent(session: s),
                      if (!s.participates(device) &&
                          !s.isClosed &&
                          !s.shared!.isClosing &&
                          s.shared!.finishes.isEmpty)
                        FilledButton(
                          onPressed: _busy || occupied
                              ? null
                              : () =>
                                    _run(() => widget.commands.suscribir(s.id)),
                          child: const Text(
                            'Suscribir esta terminal (requiere conexión)',
                          ),
                        ),
                      if (s.participates(device)) ...[
                        if (!s.shared!.finishes.containsKey(device))
                          OutlinedButton(
                            onPressed: _busy
                                ? null
                                : () => _run(() async {
                                    await widget.commands.terminarOperaciones(
                                      s.id,
                                    );
                                  }),
                            child: const Text('Terminé mis operaciones'),
                          ),
                        if (!s.isClosed)
                          FilledButton(
                            onPressed: _busy
                                ? null
                                : () => _run(() => _count(s)),
                            child: const Text('Hacer corte provisional'),
                          ),
                        for (final entry in s.shared!.proposals.entries) ...[
                          DeviceNamesBuilder(
                            builder: (context, deviceName) => Text(
                              'Conteo de ${deviceName(entry.value['device_id'] as String)} · ${cashMoney(BigInt.from(((entry.value['close'] as Map)['counted_minor']) as int))}',
                            ),
                          ),
                          if (!s.isClosed)
                            Wrap(
                              spacing: 12,
                              children: [
                                OutlinedButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _finalize(s, entry.key),
                                  child: const Text('Conciliar este conteo'),
                                ),
                                TextButton(
                                  onPressed: _busy
                                      ? null
                                      : () => _exception(s, entry.key),
                                  child: const Text('Finalizar con excepción'),
                                ),
                              ],
                            ),
                        ],
                      ],
                    ],
                  ),
                ),
              ),
          ],
        );
      },
    ),
  );
}
