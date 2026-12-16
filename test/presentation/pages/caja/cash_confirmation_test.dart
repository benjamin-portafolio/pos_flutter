import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:pos_flutter/application/printing/printer_exception.dart';
import 'package:pos_flutter/application/printing/printer_gateway.dart';
import 'package:pos_flutter/application/printing/printer_settings.dart';
import 'package:pos_flutter/application/printing/printer_settings_controller.dart';
import 'package:pos_flutter/application/printing/ticket_print_service.dart';
import '../../../support/fake_printer_gateway.dart';
import '../../../support/fake_printer_settings_store.dart';
import '../../../support/fake_ticket_encoder.dart';
import '../../../support/thermal_ticket_fixtures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/commands/ventas/confirmar_venta_command.dart';
import 'package:pos_flutter/application/commands/ventas/venta_command_service.dart';
import 'package:pos_flutter/core/di/injection.dart';
import 'package:pos_flutter/domain/repositories/confirmed_sale_repository.dart';
import 'package:pos_flutter/domain/ventas/confirmed_sale.dart';
import 'package:pos_flutter/domain/clientes/cliente.dart';
import 'package:pos_flutter/domain/repositories/cliente_repository.dart';
import 'package:pos_flutter/presentation/pages/caja/payment_method_screen.dart';
import 'package:pos_flutter/presentation/pages/caja/sale_receipt_screen.dart';
import '../../../support/pump_receipt_image.dart';

class _Service implements VentaCommandService {
  final commit = Completer<String>();
  final commands = <ConfirmarVentaCommand>[];
  @override
  Future<String> confirmar(ConfirmarVentaCommand command) {
    commands.add(command);
    return commit.future;
  }

  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Repository implements ConfirmedSaleRepository {
  @override
  Stream<List<ConfirmedSale>> watchSales() => Stream.value([
    ConfirmedSale(
      id: 'sale',
      createdAt: DateTime(2026),
      totalMinor: 10000,
      receivedMinor: 20000,
      changeMinor: 10000,
      currency: 'MXN',
      deliveryStatus: 'pending',
      reason: null,
      items: [],
    ),
  ]);
}

class _Clients implements ClienteRepository {
  @override
  Stream<List<Cliente>> watchClientes() =>
      Stream.value(const [Cliente(id: 'ana', nombre: 'Ana', telefono: '555')]);
}

void main() {
  setUp(() => getIt.registerSingleton<ConfirmedSaleRepository>(_Repository()));
  tearDown(() => getIt.unregister<ConfirmedSaleRepository>());
  for (final method in ['cash', 'transfer', 'credit']) {
    for (final failedPrint in [false, true]) {
      testWidgets(
        '$method automatic printing follows commit; failure $failedPrint keeps sale confirmed',
        (tester) async {
          debugDefaultTargetPlatformOverride = TargetPlatform.android;
          final profile = thermalProfile();
          final store = FakePrinterSettingsStore()
            ..settings = PrinterSettings(
              printers: [profile],
              defaultAddress: profile.address,
              autoPrintSaleTicket: true,
            );
          final settings = PrinterSettingsController(store);
          final gateway = FakePrinterGateway();
          if (failedPrint) gateway.writeFailure = PrinterFailure.writeFailed;
          final encoder = FakeTicketEncoder();
          final printer = TicketPrintService(gateway, encoder: encoder);
          getIt.registerSingleton<PrinterSettingsController>(settings);
          getIt.registerSingleton<PrinterGateway>(gateway);
          getIt.registerSingleton<TicketPrintService>(printer);
          final service = _Service();
          bool? result;
          try {
            await tester.pumpWidget(
              MaterialApp(
                home: Builder(
                  builder: (context) => Scaffold(
                    body: TextButton(
                      onPressed: () async {
                        result = await Navigator.of(context).push<bool>(
                          MaterialPageRoute(
                            builder: (_) => PaymentMethodScreen(
                              totalMinor: 10000,
                              saleId: 'sale',
                              expectedDraftEventId: 'draft',
                              commandService: service,
                              initialClienteId: method == 'credit'
                                  ? 'ana'
                                  : null,
                              clienteRepository: _Clients(),
                            ),
                          ),
                        );
                      },
                      child: const Text('Caja de prueba'),
                    ),
                  ),
                ),
              ),
            );
            await tester.tap(find.text('Caja de prueba'));
            await tester.pumpAndSettle();
            await tester.tap(find.byKey(Key('payment_tab_$method')));
            await tester.pumpAndSettle();
            await tester.tap(
              find.text(switch (method) {
                'cash' => 'Recibido por efectivo',
                'transfer' => 'Confirmar transferencia',
                _ => 'Confirmar crédito',
              }),
            );
            await tester.pumpAndSettle();
            if (method == 'credit') {
              await tester.tap(
                find.descendant(
                  of: find.byType(AlertDialog),
                  matching: find.text('Confirmar crédito'),
                ),
              );
              await tester.pumpAndSettle();
            }
            expect(gateway.calls, isEmpty);
            expect(find.byType(SaleReceiptScreen), findsNothing);
            service.commit.complete('confirmed');
            await pumpReceiptImage(tester);
            expect(find.byType(SaleReceiptScreen), findsOneWidget);
            expect(encoder.documents, hasLength(1));
            expect(find.text('Enviar ticket'), findsNothing);
            if (failedPrint) {
              expect(
                find.textContaining('Puede haberse impreso una parte'),
                findsOneWidget,
              );
            }
            await tester.tap(find.text('Nueva venta'));
            await tester.pumpAndSettle();
            expect(service.commands, hasLength(1));
            expect(result, isTrue);
            expect(find.byType(PaymentMethodScreen), findsNothing);
          } finally {
            await tester.pumpWidget(const SizedBox());
            await printer.dispose();
            await settings.dispose();
            getIt.unregister<PrinterSettingsController>();
            getIt.unregister<PrinterGateway>();
            getIt.unregister<TicketPrintService>();
            debugDefaultTargetPlatformOverride = null;
          }
        },
      );
    }
  }
  for (final scenario in [
    for (final input in ['', '100', '200'])
      for (final print in [false, true]) (input, print),
  ]) {
    final (input, print) = scenario;
    final action = print ? 'Cobrar e imprimir ticket' : 'Recibido por efectivo';
    testWidgets(
      'confirma $input (ticket: $print) después de commit y bloquea doble toque',
      (tester) async {
        final service = _Service();
        bool? result;
        await tester.pumpWidget(
          MaterialApp(
            home: Builder(
              builder: (context) => Scaffold(
                body: TextButton(
                  onPressed: () async {
                    result = await Navigator.of(context).push<bool>(
                      MaterialPageRoute(
                        builder: (_) => PaymentMethodScreen(
                          totalMinor: 10000,
                          saleId: 'sale',
                          expectedDraftEventId: 'draft-revision',
                          commandService: service,
                        ),
                      ),
                    );
                  },
                  child: const Text('Caja de prueba'),
                ),
              ),
            ),
          ),
        );
        await tester.tap(find.text('Caja de prueba'));
        await tester.pumpAndSettle();
        if (input.isNotEmpty) {
          await tester.enterText(
            find.byKey(const Key('cash_received_input')),
            input,
          );
        }
        await tester.tap(print ? find.byTooltip(action) : find.text(action));
        await tester.pump();
        expect(find.text('Registrando…'), findsOneWidget);
        expect(find.byType(SaleReceiptScreen), findsNothing);
        final button = tester.widget<FilledButton>(
          find.widgetWithText(FilledButton, 'Registrando…'),
        );
        expect(button.onPressed, isNull);
        expect(
          tester
              .widget<IconButton>(
                find.byWidgetPredicate(
                  (widget) =>
                      widget is IconButton &&
                      widget.tooltip == 'Cobrar e imprimir ticket',
                ),
              )
              .onPressed,
          isNull,
        );
        expect(service.commands, hasLength(1));
        expect(service.commands.single.saleId, 'sale');
        expect(service.commands.single.expectedDraftEventId, 'draft-revision');
        expect(
          service.commands.single.receivedMinor,
          input.isEmpty ? null : int.parse(input) * 100,
        );
        service.commit.complete('confirmed-event');
        if (print) {
          await pumpReceiptImage(tester);
          expect(find.byType(SaleReceiptScreen), findsOneWidget);
          expect(
            tester
                .widget<SaleReceiptScreen>(find.byType(SaleReceiptScreen))
                .saleId,
            'sale',
          );
          expect(find.byTooltip('Imprimir'), findsOneWidget);
          expect(service.commands, hasLength(1));
          await tester.tap(find.text('Nueva venta'));
        }
        await tester.pumpAndSettle();
        expect(find.byType(SaleReceiptScreen), findsNothing);
        expect(find.byType(PaymentMethodScreen), findsNothing);
        expect(find.text('Caja de prueba'), findsOneWidget);
        expect(result, isTrue);
      },
    );
  }
  for (final method in ['cash', 'transfer', 'credit']) {
    testWidgets('$method guarda y regresa a Caja con el recorrido esperado', (
      tester,
    ) async {
      final service = _Service();
      bool? result;
      await tester.pumpWidget(
        MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () async {
                  result = await Navigator.of(context).push<bool>(
                    MaterialPageRoute(
                      builder: (_) => PaymentMethodScreen(
                        totalMinor: 10000,
                        saleId: 'sale',
                        expectedDraftEventId: 'draft',
                        commandService: service,
                        clienteRepository: _Clients(),
                      ),
                    ),
                  );
                },
                child: const Text('Caja de prueba'),
              ),
            ),
          ),
        ),
      );
      await tester.tap(find.text('Caja de prueba'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Buscar cliente'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Ana'));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('cash_received_input')),
        '200',
      );
      await tester.tap(find.byKey(const Key('payment_tab_transfer')));
      await tester.pumpAndSettle();
      await tester.enterText(
        find.byKey(const Key('transfer_reference_input')),
        'Banco',
      );
      await tester.tap(find.byKey(Key('payment_tab_$method')));
      await tester.pumpAndSettle();
      await tester.tap(
        find.text(switch (method) {
          'cash' => 'Recibido por efectivo',
          'transfer' => 'Confirmar transferencia',
          _ => 'Confirmar crédito',
        }),
      );
      await tester.pumpAndSettle();
      if (method == 'credit') {
        await tester.tap(
          find.descendant(
            of: find.byType(AlertDialog),
            matching: find.text('Confirmar crédito'),
          ),
        );
        await tester.pumpAndSettle();
      }
      expect(service.commands, hasLength(1));
      final command = service.commands.single;
      expect(command.paymentMethod, method);
      expect(command.clienteId, 'ana');
      expect(command.receivedMinor, method == 'cash' ? 20000 : null);
      expect(command.paymentReference, method == 'transfer' ? 'Banco' : null);
      expect(find.byType(SaleReceiptScreen), findsNothing);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.byType(PaymentMethodScreen), findsOneWidget);
      service.commit.complete('confirmed');
      if (method == 'cash') {
        await tester.pumpAndSettle();
        expect(find.byType(SaleReceiptScreen), findsNothing);
      } else {
        await pumpReceiptImage(tester);
        expect(find.byType(SaleReceiptScreen), findsOneWidget);
        await tester.tap(find.text('Nueva venta'));
      }
      await tester.pumpAndSettle();
      expect(find.byType(PaymentMethodScreen), findsNothing);
      expect(find.text('Caja de prueba'), findsOneWidget);
      expect(result, isTrue);
    });
  }
  for (final action in ['Recibido por efectivo', 'Cobrar e imprimir ticket']) {
    testWidgets(
      '$action: insuficiente no confirma; fallo conserva captura para revisión',
      (tester) async {
        final service = _Service();
        await tester.pumpWidget(
          MaterialApp(
            home: PaymentMethodScreen(
              totalMinor: 10000,
              saleId: 'sale',
              expectedDraftEventId: 'draft',
              commandService: service,
            ),
          ),
        );
        await tester.enterText(
          find.byKey(const Key('cash_received_input')),
          '99',
        );
        await tester.pump();
        expect(
          tester
              .widget<FilledButton>(
                find.widgetWithText(FilledButton, 'Recibido por efectivo'),
              )
              .onPressed,
          isNull,
        );
        expect(
          tester
              .widget<IconButton>(
                find.byWidgetPredicate(
                  (widget) =>
                      widget is IconButton &&
                      widget.tooltip == 'Cobrar e imprimir ticket',
                ),
              )
              .onPressed,
          isNull,
        );
        await tester.enterText(
          find.byKey(const Key('cash_received_input')),
          '200',
        );
        await tester.pump();
        await tester.tap(
          action == 'Cobrar e imprimir ticket'
              ? find.byTooltip(action)
              : find.text(action),
        );
        service.commit.completeError(StateError('El borrador cambió'));
        await tester.pumpAndSettle();
        expect(find.textContaining('El borrador cambió'), findsOneWidget);
        expect(find.text('200'), findsOneWidget);
        expect(find.byType(SaleReceiptScreen), findsNothing);
      },
    );
  }
}
