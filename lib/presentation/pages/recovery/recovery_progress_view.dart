import 'dart:async';
import 'package:flutter/material.dart';

/// Counts describe the current stage, never an invented overall percentage.
class RecoveryProgressView extends StatefulWidget {
  const RecoveryProgressView({
    required this.pending,
    this.operation,
    super.key,
  });
  final Map pending;
  final Map? operation;
  @override
  State<RecoveryProgressView> createState() => _RecoveryProgressViewState();
}

class _RecoveryProgressViewState extends State<RecoveryProgressView> {
  Timer? _timer;
  @override
  void initState() {
    super.initState();
    _timer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _timer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final pending = widget.pending, operation = widget.operation;
    final publishing = pending['kind'] == 'finalize';
    final unconfirmed = pending['status'] == 'unconfirmed';
    final disconnected = pending['disconnected'] == true;
    final completed = operation?['completed'] as num?;
    final total = operation?['total'] as num?;
    final started = DateTime.tryParse(pending['started_at']?.toString() ?? '');
    final elapsed = started == null
        ? null
        : DateTime.now().toUtc().difference(started).inSeconds;
    const phases = {
      'waiting_for_lock': 'Esperando a que el servidor inicie la etapa',
      'checking_destination': 'Comprobando el destino',
      'loading_rows': 'Cargando los datos del paquete',
      'materializing': 'Preparando las tablas recuperadas',
      'rebuilding_credit': 'Reconstruyendo los saldos de clientes',
      'checking_references': 'Comprobando las referencias',
      'rebuilding_references': 'Reconstruyendo las referencias de los eventos',
      'validating_business': 'Validando la consistencia de los datos',
      'checking_materialization': 'Verificando los datos recuperados',
      'finishing_validation': 'Terminando la validación',
      'building_bootstrap':
          'Preparando los datos para vincular los dispositivos',
      'committing': 'Confirmando la publicación',
    };
    const units = {
      'rows': 'filas',
      'tables': 'tablas',
      'events': 'eventos',
      'chunks': 'lotes',
    };
    return Card(
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              unconfirmed
                  ? 'Resultado pendiente de confirmar'
                  : publishing
                  ? 'Publicando recuperación'
                  : 'Validando recuperación',
              style: Theme.of(context).textTheme.titleMedium,
            ),
            const SizedBox(height: 8),
            if (!unconfirmed)
              LinearProgressIndicator(
                value:
                    !disconnected &&
                        total != null &&
                        total > 0 &&
                        completed != null
                    ? (completed / total).clamp(0.0, 1.0)
                    : null,
              ),
            const SizedBox(height: 8),
            Text(
              unconfirmed
                  ? 'El servidor no confirma una operación en curso. Consulta el intento; antes de volver a publicar, revisa y confirma el resultado.'
                  : disconnected
                  ? 'No hay respuesta del servidor. Seguimos consultando el mismo intento; esto no confirma un fallo ni repite la publicación.'
                  : phases[operation?['phase']] ??
                        'Esperando la confirmación del servidor. Puedes salir y reanudar este intento.',
            ),
            if (!unconfirmed && !disconnected && completed != null)
              Text(
                'Avance de esta etapa: $completed${total == null ? '' : ' / $total'} ${units[operation?['unit']] ?? ''}',
              ),
            if (!unconfirmed && elapsed != null)
              Text(
                'Tiempo transcurrido: ${elapsed ~/ 60} min ${elapsed % 60} s',
              ),
          ],
        ),
      ),
    );
  }
}
