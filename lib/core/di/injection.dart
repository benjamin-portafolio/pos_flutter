import '../../application/device_names/device_names_resolver.dart';
import '../../application/device_names/device_names_runtime.dart';
import '../../application/device_names/device_names_service.dart';
import '../../application/sync/sync_status_controller.dart';
import '../../data/local/drift/app_database.dart';
import '../../application/sync/sync_installation.dart';
import '../../application/weighing/scale_session_service.dart';
import '../../application/weighing/scale_settings_controller.dart';
import '../../application/printing/ticket_print_service.dart';
import '../../application/printing/printer_settings_controller.dart';
import 'package:get_it/get_it.dart';

import '../../application/backup/backup_scheduler.dart';
import '../../application/config/app_config.dart';
import '../../application/sync/sync_availability_monitor.dart';
import 'android_backup_background_work.dart';
import 'application_dependencies.dart';
import 'data_dependencies.dart';

final getIt = GetIt.instance;

class DependencyBootstrap {
  const DependencyBootstrap({required this.appConfig});

  final AppConfig appConfig;
}

Future<DependencyBootstrap> setupDependencyInjection() async {
  final bootstrap = await registerDataDependencies(getIt);
  registerApplicationDependencies(
    getIt,
    deviceId: bootstrap.deviceId,
    appConfig: bootstrap.appConfig,
    storedSyncBaseUrl: bootstrap.storedSyncBaseUrl,
    requireWifiForServerDetection: bootstrap.requireWifiForServerDetection,
  );
  // A names file/plugin failure cannot prevent commercial startup.
  try {
    await getIt<DeviceNamesRuntime>().initialize();
  } catch (_) {
    /* Read/edit exposes the recoverable local error. */
  }
  await getIt<PrinterSettingsController>().load();
  await getIt<ScaleSettingsController>().load();
  return DependencyBootstrap(appConfig: bootstrap.appConfig);
}

Future<void> startConfiguredRuntimeServices(AppConfig config) async {
  if (!config.setupCompleted) return;
  if (config.isServerSync && config.initialSyncPending) return;
  if (getIt.isRegistered<SyncInstallation>() &&
      getIt<SyncInstallation>().needsPull) {
    return;
  }

  if (config.isServerSync) {
    getIt<SyncAvailabilityMonitor>().start();
  } else if (config.usesGoogleDriveBackup) {
    getIt<BackupScheduler>().start();
    await scheduleAndroidBackupBackgroundWork();
  }
}

Future<void> stopConfiguredRuntimeServices(AppConfig config) async {
  if (!config.setupCompleted) return;

  if (config.isServerSync && getIt.isRegistered<SyncAvailabilityMonitor>()) {
    await getIt<SyncAvailabilityMonitor>().stop();
  } else if (config.usesGoogleDriveBackup &&
      getIt.isRegistered<BackupScheduler>()) {
    await getIt<BackupScheduler>().stopAndDrain();
    await cancelAndroidBackupBackgroundWork();
  }
}

Future<DependencyBootstrap> restartDependencyInjection({
  required AppConfig previousConfig,
}) async {
  await stopConfiguredRuntimeServices(previousConfig);
  if (getIt.isRegistered<ScaleSettingsController>()) {
    await getIt<ScaleSettingsController>().dispose();
  }
  // Preserve the lease if serial I/O or CloseHandle has not completed.
  if (getIt.isRegistered<ScaleSessionService>()) {
    await getIt<ScaleSessionService>().dispose();
  }
  // reset(dispose: false) cannot terminate native work. Drain printing first;
  // any failed close stops the reset, preserving ownership of the old gateway.
  if (getIt.isRegistered<TicketPrintService>()) {
    await getIt<TicketPrintService>().dispose();
  }
  if (getIt.isRegistered<PrinterSettingsController>()) {
    await getIt<PrinterSettingsController>().dispose();
  }
  if (getIt.isRegistered<SyncStatusController>()) {
    await getIt.unregister<SyncStatusController>();
  }
  if (getIt.isRegistered<DeviceNamesResolver>()) {
    getIt<DeviceNamesResolver>().dispose();
  }
  if (getIt.isRegistered<DeviceNamesRuntime>()) {
    await getIt<DeviceNamesRuntime>().dispose();
  }
  if (getIt.isRegistered<DeviceNamesService>()) {
    await getIt<DeviceNamesService>().dispose();
  }
  if (getIt.isRegistered<AppDatabase>()) await getIt<AppDatabase>().close();
  await getIt.reset(dispose: false);

  final bootstrap = await setupDependencyInjection();
  await startConfiguredRuntimeServices(bootstrap.appConfig);
  return bootstrap;
}
