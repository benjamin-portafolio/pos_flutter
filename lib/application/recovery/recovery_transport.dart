abstract interface class RecoveryTransport {
  Future<Map<String, Object?>> request(
    String method,
    String path, {
    List<int>? bytes,
    Map<String, String> headers = const {},
  });
  void close();
}

/// A connection interruption says nothing about whether a remote write committed.
class RecoveryConnectionInterrupted implements Exception {
  const RecoveryConnectionInterrupted();
}

class RecoveryTransportFailure extends FormatException {
  RecoveryTransportFailure(this.status, this.code)
    : super('Recuperación rechazada (HTTP $status, $code).');
  final int status;
  final String code;
  @override
  String toString() => 'Recuperación rechazada (HTTP $status, $code).';
}
