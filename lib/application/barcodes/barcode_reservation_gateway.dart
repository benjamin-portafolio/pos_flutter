abstract interface class BarcodeReservationGateway {
  Future<Map<String, Object?>> reserve(String requestId, String kind);
}
