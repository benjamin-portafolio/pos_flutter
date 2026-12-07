/// Last observed capabilities per server, local to this installation.
/// Operations requiring prior compatibility must handle a missing record explicitly.
abstract class SyncCapabilityStore {
  Future<List<String>?> read(String endpoint);
  Future<void> write(String endpoint, List<String> capabilities);
}
