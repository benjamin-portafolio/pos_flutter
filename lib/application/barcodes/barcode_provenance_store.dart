abstract interface class BarcodeProvenanceStore {
  Future<String?> resolve(
    String? code,
    String? requested, {
    String? previousCode,
    String? previousSource,
  });
}
