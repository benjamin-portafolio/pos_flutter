/// Evidencia declarada por el dispositivo; no autoriza ni identifica roles remotos.
class ManualPriceMetadata {
  ManualPriceMetadata({
    required this.operationId,
    required this.userId,
    required this.deviceId,
    required this.changedAtMs,
    required this.reason,
  }) {
    if (!RegExp(
      r'^[0-9a-fA-F]{8}-[0-9a-fA-F]{4}-4[0-9a-fA-F]{3}-[89abAB][0-9a-fA-F]{3}-[0-9a-fA-F]{12}$',
    ).hasMatch(operationId)) {
      throw const FormatException('operation_id debe ser UUID v4.');
    }
    for (final value in [userId, deviceId]) {
      if (value.isEmpty || value.trim() != value || value.length > 500) {
        throw const FormatException('Contexto manual inválido.');
      }
    }
    if (changedAtMs <= 0 ||
        changedAtMs > 9007199254740991 ||
        (reason != null &&
            (reason!.isEmpty ||
                reason!.trim() != reason ||
                reason!.length > 200))) {
      throw const FormatException('Evidencia manual inválida.');
    }
  }
  final String operationId, userId, deviceId;
  final int changedAtMs;
  final String? reason;
  static const keys = {
    'operation_id',
    'user_id',
    'device_id',
    'changed_at_ms',
    'reason',
  };
  factory ManualPriceMetadata.fromJson(Map<String, Object?> j) {
    if (j.length != keys.length ||
        !keys.every(j.containsKey) ||
        j['operation_id'] is! String ||
        j['user_id'] is! String ||
        j['device_id'] is! String ||
        j['changed_at_ms'] is! int ||
        (j['reason'] != null && j['reason'] is! String)) {
      throw const FormatException('Metadatos manuales incompletos.');
    }
    return ManualPriceMetadata(
      operationId: j['operation_id'] as String,
      userId: j['user_id'] as String,
      deviceId: j['device_id'] as String,
      changedAtMs: j['changed_at_ms'] as int,
      reason: j['reason'] as String?,
    );
  }
  @override
  bool operator ==(Object other) =>
      other is ManualPriceMetadata &&
      operationId == other.operationId &&
      userId == other.userId &&
      deviceId == other.deviceId &&
      changedAtMs == other.changedAtMs &&
      reason == other.reason;
  @override
  int get hashCode =>
      Object.hash(operationId, userId, deviceId, changedAtMs, reason);

  Map<String, Object?> toJson() => {
    'operation_id': operationId,
    'user_id': userId,
    'device_id': deviceId,
    'changed_at_ms': changedAtMs,
    'reason': reason,
  };
}
