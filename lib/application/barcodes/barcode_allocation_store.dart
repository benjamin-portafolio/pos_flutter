abstract interface class BarcodeAllocationStore {
  Future<String> consumeStandalone();
  Future<String> consumeOffline();
  Future<int> remaining();
  Future<String?> pendingRequest(String kind);
  Future<String> createRequest(String kind);
  Future<String> acceptSingle(String request, Map<String, Object?> response);
  Future<void> acceptBlock(String request, Map<String, Object?> response);
}
