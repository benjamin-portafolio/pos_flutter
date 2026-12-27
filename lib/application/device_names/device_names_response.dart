class DeviceNamesResponse {
  const DeviceNamesResponse(this.status, this.body, {this.retryAfterSeconds});
  final int status;
  final Object? body;
  final int? retryAfterSeconds;
}
