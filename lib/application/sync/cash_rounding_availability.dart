import '../config/app_config_controller.dart';
import 'sync_capability_store.dart';
import 'sync_endpoint_config.dart';

/// Capacidades acreditadas; cobrar offline no inicia solicitudes remotas.
class CashRoundingAvailability {
  const CashRoundingAvailability(this.config, this.endpoint, this.store);
  final AppConfigController config;
  final SyncEndpointConfig endpoint;
  final SyncCapabilityStore store;
  static const capability = 'cash_rounding_v1';

  Future<void> requireServerSupport() async {
    if (config.config.isStandalone) return;
    final server = endpoint.baseUrl;
    final capabilities = await store.read(server);
    if (server != endpoint.baseUrl ||
        capabilities?.contains(capability) != true) {
      throw StateError(
        'Actualiza el servidor para recibir redondeos en efectivo y prueba la conexión desde Configuración.',
      );
    }
  }
}
