import 'dart:async';
import '../config/app_config_controller.dart';
import '../sync/device_wifi_connectivity.dart';
import 'barcode_allocation_store.dart';
import 'barcode_reservation_gateway.dart';

/// Generation consumes a number immediately; saving a product is a separate command.
class BarcodeGenerationService {
  BarcodeGenerationService({
    required this.config,
    required this.store,
    required this.remote,
    required this.connectivity,
    this.knownOffline,
  });
  final AppConfigController config;
  final BarcodeAllocationStore store;
  final BarcodeReservationGateway remote;
  final DeviceWifiConnectivity connectivity;
  final bool Function()? knownOffline;
  Future<String>? _inFlight;
  DateTime? _unavailableUntil;
  StreamSubscription<bool>? _subscription;

  Future<String> generate() =>
      _inFlight ??= _generate().whenComplete(() => _inFlight = null);
  Future<String> _generate() async {
    if (!config.config.isServerSync) return store.consumeStandalone();
    _subscription ??= connectivity.wifiConnectionChanges.listen((online) {
      if (online) _unavailableUntil = null;
    });
    final pending = await store.pendingRequest('single');
    final online =
        knownOffline?.call() != true &&
        (_unavailableUntil == null ||
            DateTime.now().isAfter(_unavailableUntil!)) &&
        await connectivity.isWifiConnected();
    if (pending != null) {
      if (!online) {
        throw StateError(
          'Reserva pendiente de confirmar. Conecta para resolverla antes de generar otro código.',
        );
      }
      // Never fall back after an uncertain result; the same request is retried.
      return _single(pending);
    }
    if (online) {
      // Top-up is a separate durable intent. Failure cannot consume a single request.
      await _refill();
      return _single(await store.createRequest('single'));
    }
    return store.consumeOffline();
  }

  Future<String> _single(String request) async {
    try {
      final response = await remote.reserve(
        request,
        'single',
        formatVersion: await store.requestFormat(request),
      );
      return await store.acceptSingle(request, response);
    } catch (_) {
      _unavailableUntil = DateTime.now().add(const Duration(seconds: 30));
      rethrow;
    }
  }

  Future<void> _refill({bool resolvedLegacy = false}) async {
    if (await store.remaining() > 10) return;
    final request =
        await store.pendingRequest('block') ??
        await store.createRequest('block');
    try {
      final format = await store.requestFormat(request);
      final response = await remote.reserve(
        request,
        'block',
        formatVersion: format,
      );
      await store.acceptBlock(request, response);
      // Resolve an old durable intent first, then obtain a compact block in this
      // same online generation. Probe at most once after resolving a legacy receipt.
      if (!resolvedLegacy &&
          (format == 1 || response['format_version'] == 1) &&
          await store.remaining() <= 10) {
        await _refill(resolvedLegacy: true);
      }
    } catch (_) {
      // This block intent remains pending; no number from an uncertain block is used.
      // A single reservation is independently idempotent and can still succeed.
    }
  }

  Future<void> dispose() async => _subscription?.cancel();
}
