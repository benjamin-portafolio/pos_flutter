import 'package:pos_flutter/application/commands/clientes/cliente_command_service.dart';
import 'package:pos_flutter/application/commands/clientes/crear_cliente_command.dart';
import 'package:pos_flutter/application/commands/customer_cards/customer_loyalty_command_service.dart';
import 'package:pos_flutter/application/commands/customer_cards/redeem_loyalty_points_command.dart';
import 'package:pos_flutter/application/commands/customer_cards/save_loyalty_program_command.dart';
import 'package:pos_flutter/application/commands/ventas/agregar_producto_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/confirmar_venta_command.dart';
import 'package:pos_flutter/application/commands/ventas/venta_command_service.dart';
import 'package:pos_flutter/application/sync/supplier_replenishment_availability.dart';
import 'package:pos_flutter/application/sync/sync_endpoint_config.dart';
import 'package:pos_flutter/domain/customer_cards/loyalty_program.dart';
import 'package:uuid/uuid.dart';
import '../application/customer_cards/customer_cards_test.dart'
    as card_fixtures;
import 'variant_tracking_harness.dart';

class LoyaltyRedemptionHarness extends VariantTrackingHarness {
  LoyaltyRedemptionHarness({super.mode, super.database})
    : super(isolatedSyncHarness: true);
  final capabilities = card_fixtures.Capabilities()
    ..value = [
      'customer_cards_v1',
      'customer_card_short_codes_v1',
      'customer_loyalty_v1',
      'loyalty_redemptions_v1',
    ];
  late final clients = ClienteCommandService(
    eventStore: events,
    clienteProjectionStore: clientes,
    commandContext: context,
  );
  late final loyaltyCommands = CustomerLoyaltyCommandService(
    store: loyalty,
    cards: cards,
    clientes: clientes,
    drafts: db.saleDao,
    events: events,
    context: context,
    customerCommands: clients,
    availability: SupplierReplenishmentAvailability(
      config: config,
      endpoint: SyncEndpointConfig(),
      store: capabilities,
    ),
  );
  late String customerId, variantId;
  Future<void> prepare({int target = 3}) async {
    await program(target);
    customerId = await clients.crearCliente(
      const CrearClienteCommand(nombre: 'Ana'),
    );
    variantId = (await create(tracked: false, standardCost: '6')).variantId;
  }

  Future<void> program(int target) async => card_fixtures
      .service(this, caps: capabilities)
      .saveProgram(
        SaveLoyaltyProgramCommand(
          program: LoyaltyProgram(
            name: 'Frecuentes',
            rateMicros: 1000000,
            targetPoints: target,
            benefit: 'Café de regalo',
          ),
          base: await cards.program(),
        ),
      );
  Future<void> earn({bool credit = false}) async {
    await drafts.agregar(AgregarProductoBorradorCommand(variantId: variantId));
    final draft = (await db.saleDao.findDraft(
      context.userId,
      context.deviceId,
    ))!;
    await VentaCommandService(
      drafts: db.saleDao,
      products: products,
      inventory: inventory,
      events: events,
      context: context,
      clientes: clientes,
      loyalty: loyaltyCommands,
    ).confirmar(
      ConfirmarVentaCommand(
        saleId: draft.id,
        expectedDraftEventId: draft.lastEventId!,
        expectedTotalMinor: draft.totalMinor,
        clienteId: customerId,
        paymentMethod: credit ? 'credit' : 'cash',
      ),
    );
  }

  Future<RedeemLoyaltyPointsCommand> intent({String? id}) async =>
      RedeemLoyaltyPointsCommand(
        id: id ?? const Uuid().v4(),
        clienteId: customerId,
        expectedProgramEventId: (await cards.program())!.lastEventId!,
      );
}
