import 'dart:convert';
import 'package:http/http.dart' as http;
import '../../../application/barcodes/barcode_reservation_gateway.dart';
import '../../../application/sync/sync_endpoint_config.dart';

class HttpBarcodeReservationGateway implements BarcodeReservationGateway {
  HttpBarcodeReservationGateway({
    required this.client,
    required this.endpoint,
    required this.installationId,
  });
  final http.Client client;
  final SyncEndpointConfig endpoint;
  final String installationId;
  @override
  Future<Map<String, Object?>> reserve(
    String requestId,
    String kind, {
    int formatVersion = 1,
  }) async {
    final response = await client
        .post(
          Uri.parse('${endpoint.baseUrl}/sync/barcodes/reserve'),
          headers: {'Content-Type': 'application/json'},
          body: jsonEncode({
            'installation_id': installationId,
            'request_id': requestId,
            'kind': kind,
            if (formatVersion != 1) 'format_version': formatVersion,
          }),
        )
        .timeout(const Duration(seconds: 15));
    if (response.statusCode != 200 && response.statusCode != 201) {
      String? reason;
      try {
        final body = jsonDecode(response.body);
        if (body is Map && body['message'] is String) {
          reason = body['message'] as String;
        }
      } on FormatException {
        // A proxy or an older server can return a non-JSON error body.
      }
      throw StateError(
        reason ??
            'No se pudo confirmar la reserva (${response.statusCode}). Reintenta para resolver la misma solicitud.',
      );
    }
    return Map<String, Object?>.from(jsonDecode(response.body) as Map);
  }
}
