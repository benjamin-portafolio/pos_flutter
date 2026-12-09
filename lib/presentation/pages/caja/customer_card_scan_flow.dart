import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../../../core/di/injection.dart';
import '../../../domain/repositories/sale_draft_repository.dart';
import '../../../application/sync/projections/customer_loyalty_store.dart';
import '../../../application/sync/projections/cliente_projection_store.dart';
import '../../../application/commands/customer_cards/customer_loyalty_command_service.dart';
import '../../../application/commands/customer_cards/assign_customer_card_command.dart';
import '../../../application/commands/customer_cards/enroll_customer_card_command.dart';
import '../../../application/commands/customer_cards/select_sale_customer_command.dart';
import '../../../domain/clientes/cliente.dart';
import '../gestion_clientes/cliente_picker_screen.dart';
import '../gestion_clientes/cliente_form_screen.dart';

/// Shared by HID and camera; all dialogs complete inside their reader pause.
class CustomerCardScanFlow {
  CustomerCardScanFlow({required this.repository});
  final SaleDraftRepository repository;
  Future<bool> run(
    BuildContext context,
    String code, {
    required bool Function() canContinue,
  }) async {
    bool active() => context.mounted && canContinue();
    void notice(String text) {
      if (context.mounted) {
        ScaffoldMessenger.of(
          context,
        ).showSnackBar(SnackBar(content: Text(text)));
      }
    }

    if (!getIt.isRegistered<CustomerLoyaltyStore>()) {
      notice('La identificación de tarjetas no está disponible.');
      return false;
    }
    final store = getIt<CustomerLoyaltyStore>(),
        commands = getIt<CustomerLoyaltyCommandService>();
    final original = await repository.watchCurrentDraft().first;
    final saleId =
        original?.id ?? repository.selectedDraftId ?? const Uuid().v4();
    if (!context.mounted || !active()) return false;
    var card = await store.card(code);
    if (!context.mounted || !active()) return false;
    if (card == null) {
      notice(
        'Tarjeta no encontrada. Revisa el código y la sincronización si usas servidor.',
      );
      return false;
    }
    var customerId = card.clienteId;
    if (customerId == null) {
      final choice = await showDialog<String>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Asociar tarjeta'),
          content: Text('Tarjeta $code\nSelecciona al titular.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c),
              child: const Text('Cancelar'),
            ),
            TextButton(
              onPressed: () => Navigator.pop(c, 'existing'),
              child: const Text('Cliente existente'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, 'new'),
              child: const Text('Crear cliente'),
            ),
          ],
        ),
      );
      if (!context.mounted || !active() || choice == null) return false;
      if (choice == 'new') {
        String? created;
        await Navigator.push(
          context,
          MaterialPageRoute(
            builder: (_) => ClienteFormScreen(
              onSave: (result) async {
                if (!context.mounted || !active()) {
                  throw StateError('Lectura interrumpida.');
                }
                created = await commands.enroll(
                  EnrollCustomerCardCommand(
                    code: code,
                    nombre: result.nombre,
                    telefono: result.telefono,
                  ),
                );
              },
            ),
          ),
        );
        if (!context.mounted || !active() || created == null) return false;
        customerId = created;
      } else {
        final customer = await Navigator.push<Cliente>(
          context,
          MaterialPageRoute(builder: (_) => const ClientePickerScreen()),
        );
        if (!context.mounted || !active() || customer == null) return false;
        final confirmed = await showDialog<bool>(
          context: context,
          builder: (c) => AlertDialog(
            title: const Text('Confirmar asociación'),
            content: Text('Asociar $code a ${customer.nombre}.'),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(c, false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: () => Navigator.pop(c, true),
                child: const Text('Asociar'),
              ),
            ],
          ),
        );
        if (!context.mounted || !active() || confirmed != true) return false;
        await commands.assign(
          AssignCustomerCardCommand(code: code, clienteId: customer.id),
        );
        customerId = customer.id;
      }
      card = await store.card(code);
    }
    if (!context.mounted || !active() || customerId == null) return false;
    final customer = await getIt<ClienteProjectionStore>().findById(customerId);
    if (customer == null || !customer.active) {
      notice('El titular no está disponible. Revisa la tarjeta en Clientes.');
      return false;
    }
    if (!context.mounted || !active()) return false;
    if (original?.clienteId != null && original!.clienteId != customerId) {
      final confirmed = await showDialog<bool>(
        context: context,
        builder: (c) => AlertDialog(
          title: const Text('Cambiar cliente de la venta'),
          content: Text('Esta venta se asignará a ${customer.nombre}.'),
          actions: [
            TextButton(
              onPressed: () => Navigator.pop(c, false),
              child: const Text('Cancelar'),
            ),
            FilledButton(
              onPressed: () => Navigator.pop(c, true),
              child: const Text('Cambiar cliente'),
            ),
          ],
        ),
      );
      if (!context.mounted || !active() || confirmed != true) return false;
    }
    await commands.select(
      SelectSaleCustomerCommand(
        saleId: saleId,
        expectedEventId: original?.lastEventId,
        clienteId: customerId,
        cardId: card!.cardId,
        assignmentEventId: card.assignmentEventId,
      ),
    );
    repository.selectDraft(saleId);
    notice('Cliente: ${customer.nombre}');
    return true;
  }
}
