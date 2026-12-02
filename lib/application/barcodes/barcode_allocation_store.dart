abstract interface class BarcodeAllocationStore {
  Future<String> consumeStandalone();
  Future<String> consumeOffline();

  /// Remaining compact codes; legacy blocks remain readable for transition.
  Future<int> remaining();
  Future<int> requestFormat(String request);
  Future<String?> pendingRequest(String kind);
  Future<String> createRequest(String kind);
  Future<String> acceptSingle(String request, Map<String, Object?> response);
  Future<void> acceptBlock(String request, Map<String, Object?> response);
}
