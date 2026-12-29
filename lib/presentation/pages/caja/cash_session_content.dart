import '../../device_names/device_names_builder.dart';
import 'cash_cut_print_screen.dart';
import 'package:flutter/material.dart';
import '../../../domain/caja/cash_session.dart';
import '../finanzas/widgets/financial_delivery_status_chip.dart';
import 'cash_money.dart';
import 'sale_receipt_screen.dart';

class CashSessionContent extends StatelessWidget {
  const CashSessionContent({super.key, required this.session});
  final CashSession session;
  @override
  Widget build(BuildContext context) {
    final s = session;
    final movements = [...(s.closedMovements ?? s.movements)]
      ..sort((a, b) {
        final byDate = (b.createdAt?.millisecondsSinceEpoch ?? -1).compareTo(
          a.createdAt?.millisecondsSinceEpoch ?? -1,
        );
        if (byDate != 0) return byDate;
        final bySequence = (b.localSequence ?? -1).compareTo(
          a.localSequence ?? -1,
        );
        return bySequence != 0 ? bySequence : b.id.compareTo(a.id);
      });
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Text(
          s.shared?.exceptionReason != null
              ? 'Finalizada con excepción'
              : s.isClosed
              ? (s.shared == null
                    ? 'Caja cerrada'
                    : 'Caja cerrada y conciliada')
              : s.isProvisional
              ? 'Cierre provisional'
              : 'Caja abierta',
          style: Theme.of(context).textTheme.headlineSmall,
        ),
        DeviceNamesBuilder(
          builder: (context, deviceName) =>
              Text('Terminal: ${deviceName(s.deviceId)}'),
        ),
        if (s.shared != null) ...[
          Text('Cajón compartido: ${s.shared!.name}'),
          for (final d in s.shared!.members.keys)
            DeviceNamesBuilder(
              builder: (context, deviceName) => Text(
                '${deviceName(d)} · ${s.shared!.finishes.containsKey(d) ? 'Fin de operaciones confirmado localmente' : 'Sin confirmar fin de operaciones'}',
              ),
            ),
          if (!s.shared!.isFinal)
            const Text(
              'Estado según la última información recibida. Una sincronización reciente no acredita el fin de operaciones de los demás.',
            ),
          if (s.shared!.exceptionReason != null)
            DeviceNamesBuilder(
              builder: (context, deviceName) => Text(
                'Motivo: ${s.shared!.exceptionReason}. Sin confirmar al finalizar: ${s.shared!.missingDevices.map(deviceName).join(', ')}',
              ),
            ),
          for (final p in s.shared!.proposals.entries) ...[
            DeviceNamesBuilder(
              builder: (context, deviceName) => Text(
                'Corte provisional de ${deviceName(p.value['device_id'] as String)} · ${DateTime.fromMillisecondsSinceEpoch((p.value['close'] as Map)['closed_at_ms'] as int)}',
              ),
            ),
            Text(
              'Esperado al contar: ${cashMoney(BigInt.parse((p.value['close'] as Map)['expected_minor'] as String))} · Diferencia al contar: ${cashMoney(BigInt.parse((p.value['close'] as Map)['difference_minor'] as String))}',
            ),
            Text(
              'Diferencia con movimientos conocidos ahora: ${cashMoney(BigInt.from((p.value['close'] as Map)['counted_minor'] as int) - s.currentExpectedMinor)}',
            ),
          ],
          if (s.isClosed &&
              s.movements.any(
                (m) => !(s.closedMovements ?? []).any((x) => x.id == m.id),
              )) ...[
            const Text(
              'Movimientos fuera del corte final: requieren revisión; conservan su sesión original.',
            ),
            for (final m in s.movements.where(
              (m) => !(s.closedMovements ?? []).any((x) => x.id == m.id),
            ))
              ListTile(
                title: Text(
                  '${m.direction} · ${cashMoney(BigInt.from(m.amountMinor))}',
                ),
                subtitle: SelectableText(
                  'Evento: ${m.eventId} · ${m.deliveryStatus}',
                ),
              ),
          ],
        ],
        Text(
          'Apertura: ${DateTime.fromMillisecondsSinceEpoch(s.openedAtMs)} · ${s.openedByUserId}',
        ),
        if (s.isClosed)
          Text(
            'Cierre: ${DateTime.fromMillisecondsSinceEpoch(s.closedAtMs!)} · ${s.closedByUserId}',
          ),
        Align(
          alignment: Alignment.centerLeft,
          child: FinancialDeliveryStatusChip(
            status: s.deliveryStatus,
            rejectionReason: s.rejectionReason,
          ),
        ),
        if (s.rejectionReason != null)
          Text(
            s.rejectionReason!,
            style: TextStyle(color: Theme.of(context).colorScheme.error),
          ),
        if (s.isClosed)
          Align(
            alignment: Alignment.centerLeft,
            child: OutlinedButton.icon(
              icon: const Icon(Icons.print_outlined),
              label: const Text('Imprimir corte'),
              onPressed: () => Navigator.of(context).push(
                MaterialPageRoute<void>(
                  builder: (_) => CashCutPrintScreen(session: s),
                ),
              ),
            ),
          ),
        const SizedBox(height: 16),
        Wrap(
          spacing: 24,
          runSpacing: 12,
          children: [
            _total('Fondo inicial', BigInt.from(s.openingMinor)),
            _total('Entradas', s.incomeMinor),
            _total('Salidas', s.expenseMinor),
            _total('Efectivo esperado', s.expectedMinor),
            if (s.isClosed) ...[
              _total('Efectivo contado', BigInt.from(s.countedMinor!)),
              _total('Diferencia', s.differenceMinor!),
            ],
          ],
        ),
        if (s.notes != null)
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 16),
            child: Text('Nota: ${s.notes}'),
          ),
        const SizedBox(height: 20),
        Text(
          '${movements.length} movimientos${s.isClosed ? ' incluidos en el corte' : ''}',
          style: Theme.of(context).textTheme.titleMedium,
        ),
        if (movements.isEmpty)
          const Padding(
            padding: EdgeInsets.all(20),
            child: Text(
              'Sin movimientos. El fondo inicial se cuenta una sola vez.',
            ),
          ),
        for (final m in movements)
          Card(
            child: ExpansionTile(
              key: ValueKey('cash-movement-${m.id}'),
              title: Text(
                '${m.direction == 'in' ? 'Entrada' : 'Salida'} · ${switch (m.sourceType) {
                  'sale_payment' => 'Cobro de venta',
                  'customer_payment' => 'Abono de cliente',
                  'sale_adjustment' => 'Ajuste de venta',
                  'sale_reconciliation' => 'Conciliación de venta',
                  _ => 'Registro adicional',
                }}',
              ),
              subtitle: Text(
                '${_movementDate(m.createdAt)} · '
                '${cashMoney(BigInt.from(m.amountMinor))} · ${m.deliveryStatus == "not_required"
                    ? "Local"
                    : m.deliveryStatus == "delivered"
                    ? "Sincronizado"
                    : m.deliveryStatus == "pending"
                    ? "Pendiente"
                    : "Requiere atención"}',
              ),
              children: [
                Padding(
                  padding: const EdgeInsets.all(16),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (m.saleId != null)
                        TextButton.icon(
                          onPressed: () => Navigator.of(context).push<void>(
                            MaterialPageRoute(
                              builder: (_) => SaleReceiptScreen(
                                saleId: m.saleId!,
                                returnButtonLabel: 'Volver al corte',
                              ),
                            ),
                          ),
                          icon: const Icon(Icons.receipt_long_outlined),
                          label: const Text('Ver ticket'),
                        ),
                      if (m.deviceId != null)
                        DeviceNamesBuilder(
                          builder: (context, deviceName) => Text(
                            'Terminal: ${deviceName(m.deviceId!)} · Responsable: ${m.userId}',
                          ),
                        ),
                      SelectableText('Origen: ${m.sourceId}'),
                      SelectableText('Evento: ${m.eventId}'),
                      SelectableText('Movimiento: ${m.id}'),
                      if (m.rejectionReason != null)
                        Text(
                          m.rejectionReason!,
                          style: TextStyle(
                            color: Theme.of(context).colorScheme.error,
                          ),
                        ),
                    ],
                  ),
                ),
              ],
            ),
          ),
        if (s.regularizations.isNotEmpty) ...[
          const Text(
            'Conciliaciones independientes · conservan el corte original',
          ),
          for (final r in s.regularizations)
            ListTile(
              title: Text(
                '${r.isRecovery ? 'Recuperación posterior' : 'Reconocimiento de evidencia'} · ${cashMoney(BigInt.from(r.deltaMinor))}',
              ),
              subtitle: SelectableText(
                '${r.deliveryStatus} · Evento: ${r.eventId} · Efecto: ${r.effectId}',
              ),
            ),
        ],
        const Divider(),
        SelectableText('Sesión: ${s.id}'),
        SelectableText('Apertura: ${s.openingEventId}'),
        if (s.isClosed) SelectableText('Corte: ${s.lastEventId}'),
      ],
    );
  }

  String _movementDate(DateTime? value) {
    if (value == null) return 'Fecha no disponible';
    final date = value.toLocal();
    String pad(int n) => n.toString().padLeft(2, '0');
    return '${pad(date.day)}/${pad(date.month)}/${date.year} '
        '${pad(date.hour)}:${pad(date.minute)}:${pad(date.second)}';
  }

  Widget _total(String label, BigInt amount) => SizedBox(
    width: 200,
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(label),
        Text(
          cashMoney(amount),
          style: const TextStyle(fontSize: 24, fontWeight: FontWeight.w600),
        ),
      ],
    ),
  );
}
