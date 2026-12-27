import 'dart:convert';
import 'dart:io';
import 'package:http/http.dart' as http;
import '../../application/device_names/device_names_target.dart';
import '../../application/device_names/device_names_response.dart';
import '../../application/device_names/device_names_transport.dart';
import '../../application/sync/sync_network_gate.dart';

/// Uses captured profile authorization. A legacy secret never enters commercial clients.
class HttpDeviceNamesTransport implements DeviceNamesTransport {
  HttpDeviceNamesTransport(
    this.gate, {
    http.Client? client,
    this.timeout = const Duration(seconds: 10),
  }) : _client = client;
  final SyncNetworkGate gate;
  http.Client? _client;
  final Duration timeout;
  @override
  Future<DeviceNamesResponse> send(
    DeviceNamesTarget target,
    String method,
    String path, {
    Map<String, Object?>? body,
  }) async {
    gate.beginRequest();
    // Keep the lease until the actual HTTP operation drains, even after timeout.
    final operation = () async {
      try {
        final request = http.Request(
          method,
          Uri.parse('${target.endpoint}$path'),
        )..followRedirects = false;
        request.headers.addAll({
          ...target.headers,
          'Accept': 'application/json',
          'Content-Type': 'application/json',
        });
        if (body != null) request.body = jsonEncode(body);
        final r = await http.Response.fromStream(
          await (_client ??= http.Client()).send(request),
        );
        Object? decoded;
        try {
          decoded = jsonDecode(utf8.decode(r.bodyBytes));
        } catch (_) {
          decoded = null;
        }
        final raw = r.headers['retry-after'];
        int? seconds = int.tryParse(raw ?? '');
        if (seconds == null && raw != null) {
          try {
            seconds = HttpDate.parse(raw).difference(DateTime.now()).inSeconds;
          } catch (_) {}
        }
        return DeviceNamesResponse(
          r.statusCode,
          decoded,
          retryAfterSeconds: seconds?.clamp(0, 300),
        );
      } finally {
        gate.endRequest();
      }
    }();
    return operation.timeout(timeout);
  }

  @override
  void close() => _client?.close();
}
