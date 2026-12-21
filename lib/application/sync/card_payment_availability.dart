import '../config/app_config_controller.dart';
import 'sync_capability_store.dart';
import 'sync_endpoint_config.dart';

/// Solo consulta capacidades ya acreditadas. El cobro offline nunca inicia red.
class CardPaymentAvailability {
  const CardPaymentAvailability(this.config, this.endpoint, this.store);
  final AppConfigController config;
  final SyncEndpointConfig endpoint;
  final SyncCapabilityStore store;
  static const capability = 'card_payments_v1';

  Future<void> requireServerSupport() async {
    if (config.config.isStandalone) return;
    final server = endpoint.baseUrl;
    final capabilities = await store.read(server);
    if (endpoint.baseUrl != server ||
        capabilities?.contains(capability) != true) {
      throw StateError(
        'Actualiza el servidor para recibir cobros con tarjeta y prueba la conexión desde Configuración.',
      );
    }
  }

  Future<void> requireEnabled(int bps, bool chargeCustomer) async {
    final c = config.config;
    if (!c.cardPaymentsEnabled ||
        c.cardCommissionBps != bps ||
        c.cardChargeCustomer != chargeCustomer) {
      throw StateError(
        'Cambió la configuración de tarjeta. Revisa el cobro antes de confirmar.',
      );
    }
    await requireServerSupport();
  }
}
