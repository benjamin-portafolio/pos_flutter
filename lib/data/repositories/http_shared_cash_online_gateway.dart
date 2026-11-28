import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../application/commands/caja/shared_cash_online_gateway.dart';
import '../../application/config/app_config_controller.dart';
import '../../application/sync/models/sync_event.dart';
import '../../application/sync/local_event_store.dart';
import '../../application/sync/sync_endpoint_config.dart';
import '../../application/sync/sync_health_service.dart';
import '../../application/sync/sync_persistence.dart';
import '../../application/sync/sync_pull_service.dart';
import '../../application/sync/sync_push_service.dart';

class HttpSharedCashOnlineGateway implements SharedCashOnlineGateway {
  HttpSharedCashOnlineGateway({
    required this.config,
    required this.endpoint,
    required this.persistence,
    required this.push,
    required this.pull,
    http.Client? client,
  }) : client = client ?? http.Client();
  final AppConfigController config;
  final SyncEndpointConfig endpoint;
  final SyncPersistence persistence;
  final SyncPushService push;
  final SyncPullService pull;
  final http.Client client;
  void _checkMode() {
    if (!config.config.isServerSync) {
      throw StateError('La caja compartida requiere modo servidor.');
    }
  }

  @override
  Future<void> refresh() async {
    _checkMode();
    final health = await SyncHealthService(
      endpointConfig: endpoint,
      client: client,
    ).check();
    if (!health.isAvailable ||
        !health.capabilities.contains('shared_cash_v1')) {
      throw StateError(
        'Conecta con un servidor actualizado para administrar la caja compartida.',
      );
    }
    await pull.pullAvailableEvents();
    for (var i = 0; i < 100; i++) {
      final before = await persistence.pendingEvents();
      if (before.isEmpty) return;
      await push.pushPendingEvents();
      final after = await persistence.pendingEvents();
      if (after.length >= before.length) {
        throw StateError(
          'Hay operaciones pendientes que deben sincronizarse antes de administrar la caja compartida.',
        );
      }
    }
    throw StateError(
      'Termina de sincronizar los pendientes antes de continuar.',
    );
  }

  @override
  Future<void> submit(
    SyncEvent event,
    List<LocalEventRef> refs, {
    String? adminPassword,
  }) async {
    _checkMode();
    if (refs.isEmpty || refs.any((r) => r.refId.trim().isEmpty)) {
      throw StateError('Referencias de caja inválidas.');
    }
    final response = await client
        .post(
          Uri.parse(
            '${endpoint.baseUrl}/sync/${adminPassword == null ? 'push' : 'cash/exception'}',
          ),
          headers: {
            'Content-Type': 'application/json',
            if (adminPassword != null)
              'X-POS-Admin-Authorization':
                  'Basic ${base64Encode(utf8.encode('admin:$adminPassword'))}',
          },
          body: jsonEncode({
            'device_id': event.deviceId,
            'events': [event.toPushJson()],
          }),
        )
        .timeout(const Duration(seconds: 30));
    if (response.statusCode != 200 && response.statusCode != 201) {
      throw StateError(
        'El servidor no autorizó la operación de caja (${response.statusCode}).',
      );
    }
    final data = jsonDecode(response.body) as Map;
    final result = (data['results'] as List).single as Map;
    if (result['status'] != 'accepted' &&
        !(result['status'] == 'duplicate' &&
            result['original_sync_status'] == 'synced')) {
      throw StateError(
        result['reason'] as String? ?? 'La operación no fue aceptada.',
      );
    }
    await pull.pullAvailableEvents();
  }
}
