import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:share_plus/share_plus.dart';

import '../../../application/sync/models/sync_availability_snapshot.dart';
import '../../../application/sync/models/sync_queue_entry.dart';
import '../../../application/sync/sync_status_controller.dart';
import 'sync_queue_entry_description.dart';

/// Consulta local reactiva. Solo «Sincronizar ahora» solicita sincronización.
class SyncStatusScreen extends StatefulWidget {
  const SyncStatusScreen({
    required this.controller,
    this.shareDiagnostic,
    super.key,
  });

  final SyncStatusController controller;
  final Future<ShareResult> Function(ShareParams)? shareDiagnostic;

  @override
  State<SyncStatusScreen> createState() => _SyncStatusScreenState();
}

class _SyncStatusScreenState extends State<SyncStatusScreen> {
  int _tab = 0;
  bool _syncing = false;
  bool _exporting = false;

  Future<void> _sync() async {
    setState(() => _syncing = true);
    try {
      await widget.controller.checkNow();
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No se pudo completar la sincronización. Los eventos se conservan.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _syncing = false);
    }
  }

  Future<void> _export(BuildContext buttonContext) async {
    final box = buttonContext.findRenderObject() as RenderBox;
    final origin = box.localToGlobal(Offset.zero) & box.size;
    final controller = widget.controller;
    final local = controller.local;
    if (local == null) return;
    // Diagnóstico de metadatos: no exporta payloads, usuarios ni configuración.
    final diagnostic = {
      'format': 'pos-sync-diagnostic-v1',
      'created_at': DateTime.now().toUtc().toIso8601String(),
      'is_backup': false,
      'availability': controller.availability.status.name,
      'message': controller.availability.message,
      'error': controller.error,
      'verified_at': controller.verifiedAt?.toUtc().toIso8601String(),
      'next_retry_at': controller.availability.nextRetryAt
          ?.toUtc()
          .toIso8601String(),
      'pending': local.pending,
      'problems': local.problems.length,
      'events': [
        for (final e in local.entries)
          {
            'event_id': e.eventId,
            'event_type': e.eventType,
            'aggregate_type': e.aggregateType,
            'aggregate_id': e.aggregateId,
            'local_sequence': e.localSequence,
            'created_at_local': e.createdAtLocal.toUtc().toIso8601String(),
            'delivery_status': e.deliveryStatus,
            'application_status': e.applicationStatus,
            'reason': e.reason,
            'waiting_for_event_ids': e.waitingForEventIds,
            'inspection_error': e.inspectionError,
          },
      ],
    };
    setState(() => _exporting = true);
    try {
      await (widget.shareDiagnostic ?? SharePlus.instance.share)(
        ShareParams(
          files: [
            XFile.fromData(
              Uint8List.fromList(
                utf8.encode(
                  const JsonEncoder.withIndent('  ').convert(diagnostic),
                ),
              ),
              mimeType: 'application/json',
            ),
          ],
          fileNameOverrides: ['diagnostico-sincronizacion.json'],
          title: 'Diagnóstico de sincronización',
          sharePositionOrigin: origin,
          downloadFallbackEnabled: false,
        ),
      );
    } catch (_) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text(
              'No se pudo exportar el diagnóstico. Vuelve a intentar.',
            ),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _exporting = false);
    }
  }

  @override
  Widget build(BuildContext context) => DefaultTabController(
    length: 3,
    child: AnimatedBuilder(
      animation: widget.controller,
      builder: (context, _) {
        final controller = widget.controller;
        final local = controller.local;
        final entries = local?.entries ?? const <SyncQueueEntry>[];
        final visible = entries
            .where(
              (e) => _tab == 0
                  ? e.deliveryStatus == 'pending'
                  : e.requiresAttention,
            )
            .toList();
        final busy = _syncing || controller.busy;
        return Scaffold(
          appBar: AppBar(
            title: const Text('Sincronización'),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(context).pop(),
                child: const Text('Cerrar'),
              ),
            ],
          ),
          body: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 960),
              child: CustomScrollView(
                slivers: [
                  SliverPadding(
                    padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                    sliver: SliverToBoxAdapter(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'Sincronización de este dispositivo',
                            style: Theme.of(context).textTheme.titleMedium,
                          ),
                          const SizedBox(height: 8),
                          Text(_availability(controller.availability.status)),
                          Text(controller.label),
                          if (controller.availability.message
                              case final message?)
                            Text(message),
                          const SizedBox(height: 16),
                          Wrap(
                            spacing: 24,
                            runSpacing: 8,
                            children: [
                              Text(
                                'Cambios por enviar: ${local?.pending ?? 'Consultando…'}',
                              ),
                              Text(
                                'Problemas por atender: ${local?.problems.length ?? 'Consultando…'}',
                              ),
                            ],
                          ),
                          if (entries
                                  .where((e) => e.deliveryStatus == 'pending')
                                  .firstOrNull
                              case final oldest?)
                            Text(
                              'Pendiente más antiguo: ${_date(context, oldest.createdAtLocal)}',
                            ),
                          Text(
                            'Recepción de cambios: ${controller.isCurrent
                                ? 'Al día'
                                : busy
                                ? 'Comprobando…'
                                : 'Por comprobar'}',
                          ),
                          if (controller.verifiedAt case final verified?)
                            Text(
                              'Última comprobación exitosa: ${_date(context, verified)}',
                            ),
                          if (controller.availability.nextRetryAt
                              case final retry?)
                            Text('Próximo intento: ${_date(context, retry)}'),
                          if (controller.error case final error?) ...[
                            const SizedBox(height: 8),
                            SelectableText(
                              error,
                              style: TextStyle(
                                color: Theme.of(context).colorScheme.error,
                              ),
                            ),
                          ],
                          const SizedBox(height: 16),
                          Wrap(
                            spacing: 8,
                            runSpacing: 8,
                            children: [
                              FilledButton.icon(
                                onPressed: busy ? null : _sync,
                                icon: const Icon(Icons.sync),
                                label: Text(
                                  busy ? 'Sincronizando…' : 'Sincronizar ahora',
                                ),
                              ),
                              Builder(
                                builder: (buttonContext) => OutlinedButton.icon(
                                  onPressed: local == null || _exporting
                                      ? null
                                      : () => _export(buttonContext),
                                  icon: const Icon(
                                    Icons.file_download_outlined,
                                  ),
                                  label: Text(
                                    _exporting
                                        ? 'Exportando…'
                                        : 'Exportar diagnóstico',
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 16),
                          TabBar(
                            isScrollable: true,
                            tabAlignment: TabAlignment.start,
                            onTap: (index) => setState(() => _tab = index),
                            tabs: const [
                              Tab(text: 'Por enviar'),
                              Tab(text: 'Requieren atención'),
                              Tab(text: 'Recuperación'),
                            ],
                          ),
                        ],
                      ),
                    ),
                  ),
                  if (_tab == 2)
                    const SliverPadding(
                      padding: EdgeInsets.all(16),
                      sliver: SliverToBoxAdapter(child: _RecoveryInformation()),
                    )
                  else if (local == null)
                    SliverPadding(
                      padding: const EdgeInsets.all(16),
                      sliver: SliverToBoxAdapter(
                        child: Text(
                          controller.localError == null
                              ? 'Consultando eventos locales…'
                              : 'No se pudo consultar la bitácora local. Revisa el error mostrado antes de continuar.',
                        ),
                      ),
                    )
                  else if (visible.isEmpty)
                    SliverPadding(
                      padding: const EdgeInsets.all(16),
                      sliver: SliverToBoxAdapter(
                        child: Text(
                          _tab == 0
                              ? 'No hay eventos por enviar.'
                              : 'No hay eventos que requieran atención.',
                        ),
                      ),
                    )
                  else
                    SliverPadding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      sliver: SliverList.builder(
                        itemCount: visible.length,
                        itemBuilder: (context, index) => _QueueTile(
                          key: ValueKey(visible[index].eventId),
                          entry: visible[index],
                        ),
                      ),
                    ),
                  const SliverToBoxAdapter(
                    child: Padding(
                      padding: EdgeInsets.all(16),
                      child: Text(
                        'Este estado corresponde a este dispositivo. Otros equipos pueden tener cambios pendientes de enviar.',
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    ),
  );
}

String _date(BuildContext context, DateTime value) {
  final date = value.toLocal();
  final l = MaterialLocalizations.of(context);
  return '${l.formatShortDate(date)} ${l.formatTimeOfDay(TimeOfDay.fromDateTime(date), alwaysUse24HourFormat: true)}';
}

String _availability(SyncAvailabilityStatus status) => switch (status) {
  SyncAvailabilityStatus.available => 'Servidor disponible',
  SyncAvailabilityStatus.unavailable => 'Servidor no disponible',
  SyncAvailabilityStatus.misconfigured => 'Revisar configuración del servidor',
  SyncAvailabilityStatus.checking => 'Comprobando servidor…',
  SyncAvailabilityStatus.unknown => 'Disponibilidad por comprobar',
};

class _QueueTile extends StatelessWidget {
  const _QueueTile({required this.entry, super.key});
  final SyncQueueEntry entry;

  @override
  Widget build(BuildContext context) {
    final e = entry;
    final description = SyncQueueEntryDescription.fromEntry(e);
    final status = e.applicationStatus == 'failed'
        ? 'Falló la aplicación local'
        : switch (e.deliveryStatus) {
            'conflict' => 'En conflicto',
            'rejected' => 'Rechazado',
            _ =>
              e.waitingForEventIds.isNotEmpty
                  ? 'Espera otros cambios'
                  : 'Por enviar',
          };
    return ExpansionTile(
      title: Text(description.title),
      subtitle: Text(
        '${description.details}\n${_date(context, e.createdAtLocal)} · Cambio #${e.localSequence}\n$status',
      ),
      childrenPadding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
      expandedCrossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          e.reason ??
              (e.requiresAttention
                  ? 'Revisa el estado vigente antes de registrar otra operación.'
                  : e.waitingForEventIds.isNotEmpty
                  ? 'Estos antecedentes todavía no están confirmados. Se conserva su orden de envío.'
                  : 'Sin diagnóstico disponible para este evento. Falta confirmación del servidor.'),
        ),
        if (e.inspectionError case final error?) Text(error),
        if (e.waitingForEventIds.isNotEmpty) ...[
          const SizedBox(height: 8),
          const Text('Antecedentes sin confirmar:'),
          SelectableText(e.waitingForEventIds.join('\n')),
        ],
        const SizedBox(height: 8),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('Detalles técnicos'),
          children: [
            SelectableText(
              'Evento: ${e.eventId}\nTipo: ${e.eventType}\nEntidad: ${e.aggregateType} / ${e.aggregateId}\nEntrega: ${e.deliveryStatus}\nAplicación local: ${e.applicationStatus}',
            ),
          ],
        ),
        ExpansionTile(
          tilePadding: EdgeInsets.zero,
          title: const Text('Contenido del evento'),
          children: [SelectableText(_pretty(e.payloadJson))],
        ),
      ],
    );
  }

  String _pretty(String raw) {
    try {
      return const JsonEncoder.withIndent('  ').convert(jsonDecode(raw));
    } catch (_) {
      return raw;
    }
  }
}

class _RecoveryInformation extends StatelessWidget {
  const _RecoveryInformation();

  @override
  Widget build(BuildContext context) => const Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text('Antes de una instalación limpia'),
      SizedBox(height: 8),
      Text(
        'Conserva un respaldo consistente de la base local antes de reinstalar. El servidor no puede devolver eventos que nunca recibió.',
      ),
      SizedBox(height: 16),
      Text(
        'El diagnóstico exportado es informativo: no contiene los datos necesarios para restaurar ni replicar operaciones.',
      ),
      SizedBox(height: 16),
      Text(
        'La recuperación del servidor se revisa desde Configuración. Ese flujo requiere resolver los pendientes y no sustituye el respaldo local.',
      ),
      SizedBox(height: 16),
      Text(
        'Los rechazos y conflictos no se marcan como enviados ni se recrean automáticamente. Revisa el dato vigente antes de registrar otra operación.',
      ),
    ],
  );
}
