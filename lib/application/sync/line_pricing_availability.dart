import '../config/app_config.dart';
import '../config/app_config_controller.dart';
import 'sync_capability_store.dart';
import 'sync_endpoint_config.dart';

/// Ajuste local y acreditación del endpoint actual; editar no consulta la red.
class LinePricingAvailability {
  const LinePricingAvailability({
    required this.config,
    required this.endpoint,
    required this.store,
    this.localReaderSchemaReady = true,
    bool? editsEnabled,
    bool? allReadersAccredited,
  }) : _editsEnabledOverride = editsEnabled,
       _readersOverride = allReadersAccredited;
  final AppConfigController config;
  final SyncEndpointConfig endpoint;
  final SyncCapabilityStore store;
  final bool localReaderSchemaReady;
  final bool? _editsEnabledOverride, _readersOverride;

  bool get editsEnabled =>
      _editsEnabledOverride ?? config.config.linePriceEditingEnabled;
  bool get allReadersAccredited =>
      _readersOverride ??
      config.config.linePricingReadersEndpoint == endpoint.baseUrl;

  Future<void> requireCompatible() async {
    if (!localReaderSchemaReady || !editsEnabled) {
      throw StateError('La edición individual de precios no está habilitada.');
    }
    if (config.mode == AppMode.standalone) return;
    if (!allReadersAccredited) {
      throw StateError('Falta acreditar los lectores de esta instalación.');
    }
    await requireServerSupport();
  }

  /// Usado al activar desde Ajustes, antes de persistir la elección del operador.
  /// Solo lee acreditación previa; health se solicita explícitamente desde la UI.
  Future<void> requireServerSupport() async {
    if (config.mode == AppMode.standalone) return;
    final server = endpoint.baseUrl;
    final capabilities = await store.read(server);
    if (server != endpoint.baseUrl ||
        capabilities == null ||
        !capabilities.contains('offer_pricing_v2') ||
        !capabilities.contains('line_pricing_v1')) {
      throw StateError(
        'El servidor seleccionado todavía no permite editar precios por partida. '
        'Actualiza el servidor y vuelve a intentarlo.',
      );
    }
  }
}
