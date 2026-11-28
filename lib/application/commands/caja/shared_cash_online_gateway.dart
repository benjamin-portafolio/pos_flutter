import '../../sync/models/sync_event.dart';
import '../../sync/local_event_store.dart';

abstract interface class SharedCashOnlineGateway {
  Future<void> refresh();
  Future<void> submit(
    SyncEvent event,
    List<LocalEventRef> refs, {
    String? adminPassword,
  });
}
