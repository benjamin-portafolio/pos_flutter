import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/domain/caja/cash_cut_report.dart';
import 'package:pos_flutter/domain/caja/cash_session.dart';
import 'package:pos_flutter/domain/repositories/cash_cut_report_repository.dart';
import 'package:pos_flutter/presentation/pages/caja/cash_cut_print_screen.dart';
import 'package:pos_flutter/presentation/tickets/ticket_print_action.dart';
import '../../../support/cash_cut_fixture.dart';

class _Report implements CashCutReportRepository {
  bool fail = false;
  @override
  Future<CashCutReport> load(CashSession session) async {
    if (fail) throw StateError('test');
    return cutReport();
  }
}

void main() {
  testWidgets(
    'selector prepara resumen, productos o ambos sin impresión automática',
    (t) async {
      await t.pumpWidget(
        MaterialApp(
          home: CashCutPrintScreen(
            session: cutReport().session,
            repository: _Report(),
          ),
        ),
      );
      await t.pumpAndSettle();
      TicketPrintAction action() =>
          t.widget<TicketPrintAction>(find.byType(TicketPrintAction));
      expect(action().document!.title, 'CORTE DE CAJA');
      expect(action().additionalDocuments, isEmpty);
      expect(action().autoPrint, isFalse);
      await t.tap(find.byType(DropdownButtonFormField<int>));
      await t.pumpAndSettle();
      await t.tap(find.text('Ventas por producto').last);
      await t.pumpAndSettle();
      expect(action().document!.title, 'VENTAS POR PRODUCTO');
      expect(action().additionalDocuments, isEmpty);
      await t.tap(find.byType(DropdownButtonFormField<int>));
      await t.pumpAndSettle();
      await t.tap(find.text('Ambos tickets').last);
      await t.pumpAndSettle();
      expect(action().document!.title, 'CORTE DE CAJA');
      expect(action().additionalDocuments.single.title, 'VENTAS POR PRODUCTO');
      expect(t.takeException(), isNull);
    },
  );
  testWidgets(
    'fallo de lectura no permite imprimir cifras vacías y permite reintentar',
    (t) async {
      final repository = _Report()..fail = true;
      await t.pumpWidget(
        MaterialApp(
          home: CashCutPrintScreen(
            session: cutReport().session,
            repository: repository,
          ),
        ),
      );
      await t.pumpAndSettle();
      expect(find.byType(TicketPrintAction), findsNothing);
      repository.fail = false;
      await t.tap(find.text('Reintentar'));
      await t.pumpAndSettle();
      expect(find.byType(TicketPrintAction), findsOneWidget);
    },
  );
}
