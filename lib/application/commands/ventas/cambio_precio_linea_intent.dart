import '../local_command_context.dart';
import '../../sync/payloads/manual_price_metadata.dart';
import 'cambiar_precio_linea_venta_borrador_command.dart';

/// Preparada por aplicación una sola vez; conservarla completa para reintentar.
/// Serializarla no escribe ni reserva una operación no-op.
class CambioPrecioLineaIntent {
  CambioPrecioLineaIntent({
    required this.command,
    required LocalCommandContext context,
    required this.changedAtMs,
  }) : userId = context.userId,
       deviceId = context.deviceId {
    ManualPriceMetadata(
      operationId: command.operationId,
      userId: userId,
      deviceId: deviceId,
      changedAtMs: changedAtMs,
      reason: command.reason,
    );
  }
  final CambiarPrecioLineaVentaBorradorCommand command;
  final String userId, deviceId;
  final int changedAtMs;
  Map<String, Object?> toJson() => {
    ...command.toJson(),
    'user_id': userId,
    'device_id': deviceId,
    'changed_at_ms': changedAtMs,
  };
  factory CambioPrecioLineaIntent.fromJson(Map<String, Object?> j) {
    final command = Map<String, Object?>.from(j)
      ..remove('user_id')
      ..remove('device_id')
      ..remove('changed_at_ms');
    return CambioPrecioLineaIntent(
      command: CambiarPrecioLineaVentaBorradorCommand.fromJson(command),
      context: LocalCommandContext(
        userId: j['user_id'] as String,
        deviceId: j['device_id'] as String,
      ),
      changedAtMs: j['changed_at_ms'] as int,
    );
  }
}
