import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/config/app_config.dart';

void main() {
  test(
    'precios por partida se activan explícitamente y sobreviven reinicio',
    () {
      expect(AppConfig.fromJson(const {}).linePriceEditingEnabled, isFalse);
      final active = AppConfig.initial.copyWith(linePriceEditingEnabled: true);
      expect(
        AppConfig.fromJson(active.toJson()).linePriceEditingEnabled,
        isTrue,
      );
      expect(
        active.copyWith(cashEnabled: false).linePriceEditingEnabled,
        isTrue,
      );
    },
  );

  test(
    'acreditación de lectores conserva endpoint y se retira al cambiar modo',
    () {
      final config = AppConfig.initial
          .copyWith(mode: AppMode.serverSync)
          .copyWith(
            linePriceEditingEnabled: true,
            linePricingReadersEndpoint: 'http://127.0.0.1:3000',
          );
      expect(
        AppConfig.fromJson(config.toJson()).linePricingReadersEndpoint,
        'http://127.0.0.1:3000',
      );
      expect(
        config
            .copyWith(linePricingReadersEndpoint: null)
            .linePricingReadersEndpoint,
        isNull,
      );
      expect(
        config.copyWith(mode: AppMode.standalone).linePricingReadersEndpoint,
        isNull,
      );
    },
  );
  test(
    'initial sync marker survives restart and leaves existing installs alone',
    () {
      expect(AppConfig.fromJson(const {}).initialSyncPending, isFalse);
      final pending = AppConfig.initial.copyWith(
        mode: AppMode.serverSync,
        initialSyncPending: true,
      );
      final reopened = AppConfig.fromJson(pending.toJson());
      expect(reopened.initialSyncPending, isTrue);
      expect(reopened.copyWith(cashEnabled: false).initialSyncPending, isTrue);
      expect(
        reopened.copyWith(initialSyncPending: false).initialSyncPending,
        isFalse,
      );
      expect(
        reopened.copyWith(mode: AppMode.standalone).initialSyncPending,
        isFalse,
      );
    },
  );

  test('lee PASTOR como nombre predeterminado y reemplaza el anterior', () {
    expect(AppConfig.initial.businessName, 'PASTOR');
    expect(AppConfig.fromJson(const {}).businessName, 'PASTOR');
    final decoded = AppConfig.fromJson(const {'business_name': 'Miradent'});
    expect(decoded.businessName, 'PASTOR');
    expect(decoded.toJson()['business_name'], 'PASTOR');
  });

  test('conserva el nombre personalizado del negocio al leerlo', () {
    final decoded = AppConfig.fromJson(const {'business_name': 'Mi tienda'});

    expect(decoded.businessName, 'Mi tienda');
  });

  test('initial standalone inicia sin cuenta ni respaldo remoto', () {
    expect(AppConfig.initial.mode, AppMode.standalone);
    expect(AppConfig.initial.authProvider, 'local');
    expect(AppConfig.initial.syncProvider, 'none');
    expect(AppConfig.initial.backupProvider, BackupProvider.none);
    expect(AppConfig.initial.usesGoogleDriveBackup, isFalse);
  });

  test('cambiar a serverSync desactiva respaldo Google y limpia cuenta', () {
    final config = AppConfig.initial.copyWith(
      authProvider: 'google',
      backupProvider: BackupProvider.googleDrive,
      setupCompleted: true,
      googleUserId: 'google-user',
      googleUserEmail: 'user@example.com',
      lastBackupAt: DateTime(2026),
      lastBackupLocalSequence: 12,
    );

    final serverConfig = config.copyWith(mode: AppMode.serverSync);

    expect(serverConfig.authProvider, 'backend_jwt');
    expect(serverConfig.syncProvider, 'pos_server');
    expect(serverConfig.backupProvider, BackupProvider.none);
    expect(serverConfig.googleUserId, isNull);
    expect(serverConfig.googleUserEmail, isNull);
    expect(serverConfig.lastBackupAt, isNull);
    expect(serverConfig.lastBackupLocalSequence, isNull);
  });

  test('serializa y lee metadatos de respaldo', () {
    final config = AppConfig.initial.copyWith(
      authProvider: 'google',
      backupProvider: BackupProvider.googleDrive,
      setupCompleted: true,
      googleUserId: 'google-user',
      googleUserEmail: 'user@example.com',
      backupHour: 22,
      lastBackupAt: DateTime.utc(2026, 7, 9, 3),
      lastBackupLocalSequence: 8,
    );

    final decoded = AppConfig.fromJson(config.toJson());

    expect(decoded.backupProvider, BackupProvider.googleDrive);
    expect(decoded.authProvider, 'google');
    expect(decoded.googleUserId, 'google-user');
    expect(decoded.googleUserEmail, 'user@example.com');
    expect(decoded.backupHour, 22);
    expect(decoded.lastBackupAt, DateTime.utc(2026, 7, 9, 3));
    expect(decoded.lastBackupLocalSequence, 8);
  });

  test('conserva config local sin Drive al reiniciar', () {
    final decoded = AppConfig.fromJson(const {
      'mode': 'standalone',
      'setup_completed': true,
      'auth_provider': 'local',
      'sync_provider': 'none',
      'backup_provider': 'none',
    });

    expect(decoded.authProvider, 'local');
    expect(decoded.syncProvider, 'none');
    expect(decoded.backupProvider, BackupProvider.none);
  });

  test('la captura de caja esta habilitada por defecto', () {
    expect(AppConfig.initial.cashEnabled, isTrue);
  });

  test('serializa y lee la captura de caja', () {
    final decoded = AppConfig.fromJson(
      AppConfig.initial.copyWith(cashEnabled: false).toJson(),
    );

    expect(decoded.cashEnabled, isFalse);
  });

  test('una instalacion sin la clave conserva la captura habilitada', () {
    final decoded = AppConfig.fromJson(const {
      'mode': 'standalone',
      'setup_completed': true,
      'auth_provider': 'google',
      'sync_provider': 'none',
      'backup_provider': 'google_drive',
    });

    expect(decoded.cashEnabled, isTrue);
  });

  test('copyWith conserva la captura de caja al no indicarla', () {
    final disabled = AppConfig.initial.copyWith(cashEnabled: false);

    expect(disabled.copyWith(setupCompleted: true).cashEnabled, isFalse);
    expect(disabled.copyWith(cashEnabled: true).cashEnabled, isTrue);
  });

  test('el telefono del negocio es opcional y no viene puesto', () {
    expect(AppConfig.initial.businessPhone, isNull);
    expect(
      AppConfig.fromJson(AppConfig.initial.toJson()).businessPhone,
      isNull,
    );
  });

  test('serializa y lee el telefono del negocio', () {
    final config = AppConfig.initial.copyWith(
      businessName: 'PASTOR',
      businessPhone: '55 1234 5678',
    );

    expect(AppConfig.fromJson(config.toJson()).businessPhone, '55 1234 5678');
    expect(config.copyWith(setupCompleted: true).businessPhone, '55 1234 5678');
  });

  test('un telefono en blanco se lee como vacio, no como un dato', () {
    final decoded = AppConfig.fromJson(
      AppConfig.initial.copyWith(businessPhone: '   ').toJson(),
    );

    // El pie del catálogo omite la línea de contacto: mejor sin línea que con un
    // teléfono que no existe.
    expect(decoded.businessPhone, isNull);
  });
}
