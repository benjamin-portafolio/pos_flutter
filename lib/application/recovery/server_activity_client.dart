import '../config/app_config.dart';

/// Consulta administrativa de solo lectura, independiente del sync local.
abstract class ServerActivityClient {
  Future<Map<String, Object?>> listEvents({
    required AppMode mode,
    required String destination,
    required String credential,
    Map<String, Object?>? snapshot,
    String? before,
  });

  Future<Map<String, Object?>> eventDetails({
    required AppMode mode,
    required String destination,
    required String credential,
    required Map<String, Object?> snapshot,
    required String eventId,
  });

  void cancel();
}
