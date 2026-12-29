import '../../device_names/device_names_builder.dart';
import 'package:flutter/material.dart';
import '../../../domain/caja/cash_session.dart';
import '../../../domain/repositories/cash_repository.dart';
import 'cash_money.dart';

/// Consolidates selected individual cuts without replacing their physical counts.
class CashConsolidatedScreen extends StatefulWidget {
  const CashConsolidatedScreen({super.key, required this.repository});
  final CashRepository repository;
  @override
  State<CashConsolidatedScreen> createState() => _CashConsolidatedScreenState();
}

class _CashConsolidatedScreenState extends State<CashConsolidatedScreen> {
  final _selected = <String>{};
  late final _sessions = widget.repository.watchSessions();
  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Consolidado de cortes individuales')),
    body: StreamBuilder<List<CashSession>>(
      stream: _sessions,
      builder: (context, snapshot) {
        if (snapshot.hasError) {
          return const Center(
            child: Text('No se pudieron consultar los cortes.'),
          );
        }
        if (!snapshot.hasData) {
          return const Center(child: CircularProgressIndicator());
        }
        final cuts = snapshot.data!
            .where((s) => s.shared == null && s.isClosed)
            .toList();
        final selected = cuts.where((s) => _selected.contains(s.id)).toList();
        final counted = selected.fold(
          BigInt.zero,
          (n, s) => n + BigInt.from(s.countedMinor!),
        );
        final expected = selected.fold(
          BigInt.zero,
          (n, s) => n + s.expectedMinor,
        );
        return ListView(
          padding: const EdgeInsets.all(24),
          children: [
            const Text(
              'Selecciona los cortes que deseas sumar. Cada cajón conserva su conteo, responsable y diferencia.',
            ),
            Text(
              '${selected.length} cortes · Contado: ${cashMoney(counted)} · Esperado: ${cashMoney(expected)} · Diferencia: ${cashMoney(counted - expected)}',
            ),
            for (final s in cuts)
              CheckboxListTile(
                value: _selected.contains(s.id),
                onChanged: (v) => setState(() {
                  if (v == true) {
                    _selected.add(s.id);
                  } else {
                    _selected.remove(s.id);
                  }
                }),
                title: DeviceNamesBuilder(
                  builder: (context, deviceName) => Text(
                    '${deviceName(s.deviceId)} · ${DateTime.fromMillisecondsSinceEpoch(s.closedAtMs!)}',
                  ),
                ),
                subtitle: Text(
                  'Contado: ${cashMoney(BigInt.from(s.countedMinor!))} · Diferencia: ${cashMoney(s.differenceMinor!)} · ${switch (s.deliveryStatus) {
                    'not_required' => 'Local',
                    'delivered' => 'Sincronizado',
                    'pending' => 'Pendiente',
                    _ => 'Requiere atención',
                  }}',
                ),
              ),
            if (cuts.isEmpty) const Text('Todavía no hay cortes individuales.'),
          ],
        );
      },
    ),
  );
}
