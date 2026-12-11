import '../config/app_config.dart';

abstract interface class EmptyDeviceEnrollment {
  /// Returns true when the caller must reopen the runtime before operating.
  Future<bool> checkAndInstall(
    String endpoint, {
    required AppMode mode,
    AppConfig? setupConfig,
    bool preferCurrentSnapshot = false,
    void Function(int receivedBytes, int totalBytes)? onProgress,
    required void Function() onDownloading,
  });
}
