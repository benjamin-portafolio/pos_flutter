import '../../device_names/device_names_builder.dart';
import 'package:flutter/material.dart';
import '../../../application/config/app_config.dart';
import '../../../application/config/app_config_controller.dart';
import '../../../application/tickets/cash_cut_tickets.dart';
import '../../../application/tickets/ticket_document.dart';
import '../../../core/di/injection.dart';
import '../../../domain/caja/cash_cut_report.dart';
import '../../../domain/caja/cash_session.dart';
import '../../../domain/repositories/cash_cut_report_repository.dart';
import '../../tickets/ticket_print_action.dart';

/// Selección explícita y vista previa común al cierre y al historial.
class CashCutPrintScreen extends StatefulWidget {
  const CashCutPrintScreen({super.key, required this.session, this.repository});
  final CashSession session;
  final CashCutReportRepository? repository;
  @override
  State<CashCutPrintScreen> createState() => _CashCutPrintScreenState();
}

class _CashCutPrintScreenState extends State<CashCutPrintScreen> {
  late Future<CashCutReport> _report = _load();
  int _selection = 0;
  Future<CashCutReport> _load() =>
      (widget.repository ?? getIt<CashCutReportRepository>()).load(
        widget.session,
      );
  late final _businessName = getIt.isRegistered<AppConfigController>()
      ? getIt<AppConfigController>().config.businessName
      : AppConfig.defaultBusinessName;
  @override
  Widget build(BuildContext context) => DeviceNamesBuilder(
    builder: (context, deviceName) => Scaffold(
      appBar: AppBar(title: const Text('Imprimir corte')),
      body: FutureBuilder<CashCutReport>(
        future: _report,
        builder: (context, snapshot) {
          if (snapshot.hasError) {
            return Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Text('No se pudieron preparar los tickets del corte.'),
                  FilledButton(
                    onPressed: () => setState(() {
                      _report = _load();
                    }),
                    child: const Text('Reintentar'),
                  ),
                ],
              ),
            );
          }
          if (!snapshot.hasData) {
            return const Center(child: CircularProgressIndicator());
          }
          final tickets = CashCutTickets(
            snapshot.data!,
            businessName: _businessName,
            deviceLabel: deviceName,
          );
          final documents = [
            if (_selection != 1) tickets.summary,
            if (_selection != 0) tickets.products,
          ];
          return ListView(
            padding: const EdgeInsets.all(24),
            children: [
              DropdownButtonFormField<int>(
                initialValue: _selection,
                decoration: const InputDecoration(
                  labelText: 'Tickets a imprimir',
                ),
                items: const [
                  DropdownMenuItem(value: 0, child: Text('Resumen de caja')),
                  DropdownMenuItem(
                    value: 1,
                    child: Text('Ventas por producto'),
                  ),
                  DropdownMenuItem(value: 2, child: Text('Ambos tickets')),
                ],
                onChanged: (value) {
                  if (value != null) setState(() => _selection = value);
                },
              ),
              TicketPrintAction(
                key: ValueKey(_selection),
                document: documents.first,
                additionalDocuments: documents.skip(1).toList(),
              ),
              for (final document in documents) _preview(document),
            ],
          );
        },
      ),
    ),
  );
  Widget _preview(TicketDocument document) => Card(
    child: Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Text(document.businessName ?? '', textAlign: TextAlign.center),
          Text(
            document.title,
            style: Theme.of(context).textTheme.titleLarge,
            textAlign: TextAlign.center,
          ),
          Text(document.identifier),
          Text('Cierre: ${document.date}'),
          for (final detail in document.details) Text(detail),
          const Divider(),
          for (final row in document.itemRows)
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Text('${row[0]}\n${row[2]} · ${row[1]} · ${row[3]}'),
            ),
          for (final total in document.totals)
            Wrap(
              alignment: WrapAlignment.spaceBetween,
              children: [Text(total.$1), Text(total.$2)],
            ),
          if (document.footer != null) Text(document.footer!),
        ],
      ),
    ),
  );
}
