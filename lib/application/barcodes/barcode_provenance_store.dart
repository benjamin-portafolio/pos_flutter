abstract interface class BarcodeProvenanceStore {
  Future<int?> generatedAtMs(String? code);
  Future<String?> resolve(
    String? code,
    String? requested, {
    String? previousCode,
    String? previousSource,
  });
}
