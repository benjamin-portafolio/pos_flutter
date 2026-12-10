import '../../sync/payloads/inventory_movement_payload.dart';
import 'package:uuid/uuid.dart';
import '../../sync/local_event_store.dart';
import '../../sync/models/sync_event.dart';
import '../../sync/payloads/customer_card_assigned_payload.dart';
import '../../sync/payloads/cliente_venta_borrador_seleccionado_payload.dart';
import '../../sync/payloads/loyalty_sale_snapshot.dart';
import '../../sync/projections/customer_loyalty_store.dart';
import '../../sync/projections/customer_card_store.dart';
import '../../sync/projections/cliente_projection_store.dart';
import '../../sync/projections/sale_draft_projection_store.dart';
import '../../sync/supplier_replenishment_availability.dart';
import '../clientes/cliente_command_service.dart';
import '../clientes/crear_cliente_command.dart';
import 'enroll_customer_card_command.dart';
import '../local_command_context.dart';
import 'assign_customer_card_command.dart';
import 'select_sale_customer_command.dart';
import 'redeem_loyalty_points_command.dart';
import '../../sync/payloads/loyalty_points_redeemed_payload.dart';

class CustomerLoyaltyCommandService {
  CustomerLoyaltyCommandService({
    required this.store,
    required this.cards,
    required this.clientes,
    required this.drafts,
    required this.events,
    required this.context,
    required this.availability,
    required this.customerCommands,
  });
  final ClienteCommandService customerCommands;
  final CustomerLoyaltyStore store;
  final CustomerCardStore cards;
  final ClienteProjectionStore clientes;
  final SaleDraftProjectionStore drafts;
  final LocalEventStore events;
  final LocalCommandContext context;
  final SupplierReplenishmentAvailability availability;
  Future<void> redeem(
    RedeemLoyaltyPointsCommand command,
  ) => store.atomic(() async {
    InventoryMovementPayload.requiredUuidV4(command.id, 'canje_id');
    InventoryMovementPayload.requiredUuidV4(command.clienteId, 'cliente_id');
    InventoryMovementPayload.requiredUuidV4(
      command.expectedProgramEventId,
      'program_event_id',
    );
    final prior = await store.redemptionEvent(command.id);
    if (prior != null) {
      final payload = LoyaltyPointsRedeemedPayload.fromJson(prior.payload);
      if (payload.clienteId == command.clienteId &&
          payload.programEventId == command.expectedProgramEventId &&
          prior.applicationStatus == 'applied' &&
          !['rejected', 'conflict'].contains(prior.deliveryStatus)) {
        return;
      }
      throw StateError(
        'El intento de canje ya existe con otro estado. Consulta el historial.',
      );
    }
    await availability.requireCompatible(
      capability: LoyaltyPointsRedeemedPayload.capability,
      operation: 'canjear puntos',
    );
    final customer = await clientes.findById(command.clienteId);
    final current = await cards.program();
    if (customer == null ||
        !customer.active ||
        customer.createdEventId == null) {
      throw StateError('Cliente no disponible.');
    }
    if (current == null ||
        !current.active ||
        current.program == null ||
        current.lastEventId != command.expectedProgramEventId) {
      throw StateError(
        'El programa cambió. Revisa la meta y confirma de nuevo.',
      );
    }
    final payload = LoyaltyPointsRedeemedPayload(
      clienteId: customer.id,
      clienteEventId: customer.createdEventId!,
      programEventId: current.lastEventId!,
      program: current.program!,
      occurredAtMs: DateTime.now().millisecondsSinceEpoch,
      balanceEventIds: await store.redemptionDependencies(customer.id),
    );
    final balance = await store.watchBalance(customer.id).first;
    if (balance.available < payload.pointsAtoms) {
      throw StateError(
        'Los puntos disponibles ya no alcanzan para este canje.',
      );
    }
    _refs(payload.refs);
    await events.appendAndApply(
      SyncEvent(
        eventId: command.id,
        aggregateType: LoyaltyPointsRedeemedPayload.aggregateType,
        aggregateId: customer.id,
        eventType: LoyaltyPointsRedeemedPayload.eventType,
        deviceId: context.deviceId,
        userId: context.userId,
        baseVersion: 1,
        createdAtLocal: DateTime.fromMillisecondsSinceEpoch(
          payload.occurredAtMs,
        ),
        payload: payload.toJson(),
      ),
      refs: payload.refs,
    );
  });
  Future<String> enroll(EnrollCustomerCardCommand c) => store.atomic(() async {
    final id = await customerCommands.crearCliente(
      CrearClienteCommand(nombre: c.nombre, telefono: c.telefono),
    );
    await assign(AssignCustomerCardCommand(code: c.code, clienteId: id));
    return id;
  });
  Future<void> assign(AssignCustomerCardCommand c) => store.atomic(() async {
    await availability.requireCompatible(
      capability: CustomerCardAssignedPayload.capability,
      operation: 'asociar tarjetas de clientes',
    );
    final card = await store.card(c.code.trim());
    final customer = await clientes.findById(c.clienteId);
    if (card == null || customer == null || !customer.active) {
      throw StateError('Tarjeta o cliente no disponible.');
    }
    if (card.clienteId != null) {
      if (card.clienteId == c.clienteId) return;
      throw StateError('La tarjeta ya tiene otro titular.');
    }
    final p = CustomerCardAssignedPayload(
      cardId: card.cardId,
      issuedEventId: card.issuedEventId,
      clienteId: customer.id,
      clienteEventId: customer.createdEventId!,
    );
    _refs(p.refs);
    await events.appendAndApply(
      SyncEvent(
        eventId: const Uuid().v4(),
        aggregateType: CustomerCardAssignedPayload.aggregateType,
        aggregateId: p.cardId,
        eventType: CustomerCardAssignedPayload.eventType,
        deviceId: context.deviceId,
        userId: context.userId,
        baseVersion: 1,
        createdAtLocal: DateTime.now(),
        payload: p.toJson(),
      ),
      refs: p.refs,
    );
  });
  Future<void> select(SelectSaleCustomerCommand c) => store.atomic(() async {
    InventoryMovementPayload.requiredUuidV4(c.saleId, 'sale_id');
    final sale = await drafts.findById(c.saleId);
    if ((sale == null && c.expectedEventId != null) ||
        await drafts.wasCleared(c.saleId)) {
      throw StateError('La venta ya no está disponible.');
    }
    if (sale != null && sale.lastEventId != c.expectedEventId) {
      throw StateError('La venta cambió. Vuelve a escanear.');
    }
    if (c.clienteId != null) {
      final customer = await clientes.findById(c.clienteId!);
      if (customer == null || !customer.active) {
        throw StateError('Cliente no disponible.');
      }
    }
    final p = ClienteVentaBorradorSeleccionadoPayload(
      clienteId: c.clienteId,
      cardId: c.cardId,
      assignmentEventId: c.assignmentEventId,
    );
    final refs = [
      LocalEventRef.affects(refType: 'sale', refId: c.saleId),
      if (c.clienteId != null)
        LocalEventRef.uses(refType: 'cliente', refId: c.clienteId!),
    ];
    _refs(refs);
    await events.appendAndApply(
      SyncEvent(
        eventId: const Uuid().v4(),
        aggregateType: pAggregate,
        aggregateId: c.saleId,
        eventType: ClienteVentaBorradorSeleccionadoPayload.eventType,
        deviceId: context.deviceId,
        userId: context.userId,
        baseVersion: sale?.version ?? 0,
        createdAtLocal: DateTime.now(),
        payload: p.toJson(),
      ),
      refs: refs,
    );
  });
  static const pAggregate =
      ClienteVentaBorradorSeleccionadoPayload.aggregateType;
  Future<LoyaltySaleSnapshot?> snapshot(
    String saleId,
    String? customerId,
  ) async {
    if (customerId == null) return null;
    final program = await cards.program();
    if (program?.program == null) return null;
    await availability.requireCompatible(
      capability: CustomerCardAssignedPayload.capability,
      operation: 'acumular puntos',
    );
    final selection = await store.selection(saleId);
    final fromCard = selection?.clienteId == customerId;
    return LoyaltySaleSnapshot(
      programEventId: program!.lastEventId!,
      program: program.program!,
      cardId: fromCard ? selection?.cardId : null,
      assignmentEventId: fromCard ? selection?.assignmentEventId : null,
    );
  }

  void _refs(List<LocalEventRef> refs) {
    if (context.userId.trim().isEmpty || context.deviceId.trim().isEmpty) {
      throw StateError('Contexto de cliente inválido.');
    }
    if (refs.any((r) => r.refType.isEmpty || r.refId.isEmpty) ||
        refs
                .map((r) => '${r.refType}:${r.refId}:${r.relationship}')
                .toSet()
                .length !=
            refs.length) {
      throw StateError('Referencias de clientes inválidas.');
    }
  }
}
