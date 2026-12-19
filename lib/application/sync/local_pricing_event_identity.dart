import 'models/sync_event.dart';

/// Identidad de una operación local: el orden de claves JSON no es significativo.
class LocalPricingEventIdentity {
  static bool jsonEqual(Object? a, Object? b) {
    if (a is Map && b is Map) {
      return a.length == b.length &&
          a.keys.every((k) => b.containsKey(k) && jsonEqual(a[k], b[k]));
    }
    if (a is List && b is List) {
      if (a.length != b.length) return false;
      for (var i = 0; i < a.length; i++) {
        if (!jsonEqual(a[i], b[i])) return false;
      }
      return true;
    }
    return a == b;
  }

  /// La secuencia local es asignada por el store, no pertenece a la intención.
  static bool same(SyncEvent a, SyncEvent b) =>
      a.eventId == b.eventId &&
      a.aggregateType == b.aggregateType &&
      a.aggregateId == b.aggregateId &&
      a.eventType == b.eventType &&
      a.userId == b.userId &&
      a.deviceId == b.deviceId &&
      a.baseVersion == b.baseVersion &&
      a.baseServerSequence == b.baseServerSequence &&
      a.serverSequence == b.serverSequence &&
      a.createdAtServer == b.createdAtServer &&
      a.createdAtLocal.isAtSameMomentAs(b.createdAtLocal) &&
      a.deliveryStatus == b.deliveryStatus &&
      jsonEqual(a.payload, b.payload);
}
