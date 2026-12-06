import '../models/sync_event.dart';
import 'supplier_order_layout_projection.dart';

abstract interface class SupplierOrderLayoutStore {
  Future<T> atomic<T>(Future<T> Function() action);
  Future<SupplierOrderLayoutProjection?> find(String supplierId);
  Stream<SupplierOrderLayoutProjection?> watch(String supplierId);
  Future<void> save(SupplierOrderLayoutProjection layout);
  Future<void> delete(String id);
  Future<void> acknowledge(String id, int sequence);

  /// Acredita proveedor y variantes agregadas; devuelve las bases del catálogo utilizadas.
  Future<List<String>> catalogDependencies(
    String supplierId,
    List<String> variants,
    List<String> before,
  );
  Future<void> restore(SyncEvent event);
}
