enum AppMode {
  standalone,
  serverSync;

  String get storageValue {
    return switch (this) {
      AppMode.standalone => 'standalone',
      AppMode.serverSync => 'server_sync',
    };
  }

  String get label {
    return switch (this) {
      AppMode.standalone => 'Local',
      AppMode.serverSync => 'Servidor',
    };
  }

  static AppMode fromStorage(Object? value) {
    return switch (value) {
      'server_sync' => AppMode.serverSync,
      _ => AppMode.standalone,
    };
  }
}

enum BackupProvider {
  none,
  googleDrive;

  String get storageValue {
    return switch (this) {
      BackupProvider.none => 'none',
      BackupProvider.googleDrive => 'google_drive',
    };
  }

  String get label {
    return switch (this) {
      BackupProvider.none => 'Sin respaldo',
      BackupProvider.googleDrive => 'Google Drive',
    };
  }

  static BackupProvider fromStorage(Object? value) {
    return switch (value) {
      'google_drive' => BackupProvider.googleDrive,
      _ => BackupProvider.none,
    };
  }
}

class AppConfig {
  const AppConfig({
    required this.mode,
    required this.setupCompleted,
    required this.businessName,
    this.businessNameCustomized = false,
    required this.userId,
    required this.userName,
    required this.authProvider,
    required this.syncProvider,
    required this.backupProvider,
    required this.backupHour,
    this.googleUserId,
    this.googleUserEmail,
    this.lastBackupAt,
    this.lastBackupLocalSequence,
    this.lastBackupDataRevision,
    this.businessPhone,
    this.cashEnabled = true,
    this.cashRoundingEnabled = false,
    this.bankEnabled = true,
    this.cardPaymentsEnabled = false,
    this.cardCommissionBps,
    this.cardChargeCustomer = false,
    this.linePriceEditingEnabled = false,
    this.linePricingReadersEndpoint,
    this.initialSyncPending = false,
  });

  static const defaultBusinessName = 'PASTOR';
  static const defaultUserId = 'user_active';
  static const defaultUserName = 'Benjamin Alvarado';
  static const defaultBackupHour = 3;

  static const initial = AppConfig(
    mode: AppMode.standalone,
    setupCompleted: false,
    businessName: defaultBusinessName,
    userId: defaultUserId,
    userName: defaultUserName,
    authProvider: 'local',
    syncProvider: 'none',
    backupProvider: BackupProvider.none,
    backupHour: defaultBackupHour,
    cashEnabled: true,
    bankEnabled: true,
  );

  final AppMode mode;
  final bool setupCompleted;

  /// Preparación inicial pendiente; persiste entre reinicios, solo en servidor.
  final bool initialSyncPending;
  final String businessName;

  /// Distingue un nombre capturado de la antigua sustitución del nombre inicial.
  final bool businessNameCustomized;
  final String userId;
  final String userName;
  final String authProvider;
  final String syncProvider;
  final BackupProvider backupProvider;
  final String? googleUserId;
  final String? googleUserEmail;
  final int backupHour;
  final DateTime? lastBackupAt;
  final int? lastBackupLocalSequence;

  /// Incluye artefactos PDF publicados sin un evento comercial nuevo.
  final int? lastBackupDataRevision;

  /// Teléfono o whatsapp de contacto del negocio. Es opcional y hoy no tiene
  /// pantalla que lo edite: lo consume el pie del catálogo en PDF, que omite la
  /// línea de contacto cuando está vacío. La instalación no lo rellena, así que
  /// el PDF sale sin línea de contacto hasta que exista esa pantalla.
  final String? businessPhone;

  /// Habilita la captura de caja en esta instalacion. No es un evento: no se
  /// sincroniza y el servidor no lo valida.
  final bool cashEnabled;

  /// Redondea solo ventas en efectivo con corte habilitado; elección por terminal.
  final bool cashRoundingEnabled;

  /// Habilita la declaración del saldo en cuenta bancaria en esta
  /// instalacion. Igual que `cashEnabled` es un ajuste local, no un evento: no
  /// se sincroniza y el servidor no lo valida. Desactivarlo oculta la
  /// declaración, no borra lo ya declarado.
  final bool bankEnabled;

  /// Ajustes locales de la terminal. Cada pago conserva su propio snapshot.
  final bool cardPaymentsEnabled, cardChargeCustomer;
  final int? cardCommissionBps;

  /// Permite elegir normal/oferta/manual por partida en esta terminal.
  /// Es configuración local, ajena a los eventos y al respaldo comercial.
  final bool linePriceEditingEnabled;

  /// Servidor cuyos equipos el operador confirmó como lectores actualizados.
  /// Nunca se deduce de las capacidades del backend ni aplica a otro endpoint.
  final String? linePricingReadersEndpoint;

  bool get isStandalone => mode == AppMode.standalone;

  bool get isServerSync => mode == AppMode.serverSync;

  bool get usesGoogleDriveBackup =>
      isStandalone && backupProvider == BackupProvider.googleDrive;

  static String defaultAuthProviderForMode(AppMode mode) {
    return switch (mode) {
      AppMode.standalone => 'local',
      AppMode.serverSync => 'backend_jwt',
    };
  }

  static String defaultSyncProviderForMode(AppMode mode) {
    return switch (mode) {
      AppMode.standalone => 'none',
      AppMode.serverSync => 'pos_server',
    };
  }

  static BackupProvider defaultBackupProviderForMode(AppMode mode) {
    return switch (mode) {
      AppMode.standalone => BackupProvider.none,
      AppMode.serverSync => BackupProvider.none,
    };
  }

  AppConfig copyWith({
    AppMode? mode,
    bool? setupCompleted,
    bool? initialSyncPending,
    String? businessName,
    String? userId,
    String? userName,
    String? authProvider,
    String? syncProvider,
    BackupProvider? backupProvider,
    Object? googleUserId = _sentinel,
    Object? googleUserEmail = _sentinel,
    int? backupHour,
    Object? lastBackupAt = _sentinel,
    Object? lastBackupLocalSequence = _sentinel,
    Object? lastBackupDataRevision = _sentinel,
    Object? businessPhone = _sentinel,
    bool? cashEnabled,
    bool? cashRoundingEnabled,
    bool? bankEnabled,
    bool? cardPaymentsEnabled,
    Object? cardCommissionBps = _sentinel,
    bool? cardChargeCustomer,
    bool? linePriceEditingEnabled,
    Object? linePricingReadersEndpoint = _sentinel,
  }) {
    final nextMode = mode ?? this.mode;
    final modeChanged = mode != null && mode != this.mode;
    final nextBackupProvider =
        backupProvider ??
        (modeChanged
            ? defaultBackupProviderForMode(nextMode)
            : this.backupProvider);
    final clearsGoogleIdentity =
        nextMode == AppMode.serverSync ||
        nextBackupProvider != BackupProvider.googleDrive;

    return AppConfig(
      mode: nextMode,
      setupCompleted: setupCompleted ?? this.setupCompleted,
      initialSyncPending:
          nextMode == AppMode.serverSync &&
          (initialSyncPending ?? this.initialSyncPending),
      businessName: businessName ?? this.businessName,
      businessNameCustomized: businessName != null || businessNameCustomized,
      userId: userId ?? this.userId,
      userName: userName ?? this.userName,
      authProvider:
          authProvider ??
          (modeChanged
              ? defaultAuthProviderForMode(nextMode)
              : this.authProvider),
      syncProvider:
          syncProvider ??
          (modeChanged
              ? defaultSyncProviderForMode(nextMode)
              : this.syncProvider),
      backupProvider: nextBackupProvider,
      googleUserId: clearsGoogleIdentity
          ? null
          : _valueOrCurrent<String?>(googleUserId, this.googleUserId),
      googleUserEmail: clearsGoogleIdentity
          ? null
          : _valueOrCurrent<String?>(googleUserEmail, this.googleUserEmail),
      backupHour: backupHour ?? this.backupHour,
      lastBackupAt: clearsGoogleIdentity
          ? null
          : _valueOrCurrent<DateTime?>(lastBackupAt, this.lastBackupAt),
      lastBackupLocalSequence: clearsGoogleIdentity
          ? null
          : _valueOrCurrent<int?>(
              lastBackupLocalSequence,
              this.lastBackupLocalSequence,
            ),
      lastBackupDataRevision: clearsGoogleIdentity
          ? null
          : businessName != null && identical(lastBackupDataRevision, _sentinel)
          ? null
          : _valueOrCurrent<int?>(
              lastBackupDataRevision,
              this.lastBackupDataRevision,
            ),
      businessPhone: _valueOrCurrent<String?>(
        businessPhone,
        this.businessPhone,
      ),
      cashEnabled: cashEnabled ?? this.cashEnabled,
      cashRoundingEnabled: cashRoundingEnabled ?? this.cashRoundingEnabled,
      bankEnabled: bankEnabled ?? this.bankEnabled,
      cardPaymentsEnabled: cardPaymentsEnabled ?? this.cardPaymentsEnabled,
      cardCommissionBps: _valueOrCurrent<int?>(
        cardCommissionBps,
        this.cardCommissionBps,
      ),
      cardChargeCustomer: cardChargeCustomer ?? this.cardChargeCustomer,
      linePriceEditingEnabled:
          linePriceEditingEnabled ?? this.linePriceEditingEnabled,
      linePricingReadersEndpoint: modeChanged
          ? null
          : _valueOrCurrent<String?>(
              linePricingReadersEndpoint,
              this.linePricingReadersEndpoint,
            ),
    );
  }

  Map<String, Object?> toJson() {
    return {
      'mode': mode.storageValue,
      'setup_completed': setupCompleted,
      'initial_sync_pending': initialSyncPending,
      'business_name': businessName,
      'business_name_customized': businessNameCustomized,
      'user_id': userId,
      'user_name': userName,
      'auth_provider': authProvider,
      'sync_provider': syncProvider,
      'backup_provider': backupProvider.storageValue,
      'google_user_id': googleUserId,
      'google_user_email': googleUserEmail,
      'backup_hour': backupHour,
      'last_backup_at': lastBackupAt?.toUtc().toIso8601String(),
      'last_backup_local_sequence': lastBackupLocalSequence,
      'last_backup_data_revision': lastBackupDataRevision,
      'business_phone': businessPhone,
      'cash_enabled': cashEnabled,
      'cash_rounding_enabled': cashRoundingEnabled,
      'bank_enabled': bankEnabled,
      'card_payments_enabled': cardPaymentsEnabled,
      'card_commission_bps': cardCommissionBps,
      'card_charge_customer': cardChargeCustomer,
      'line_price_editing_enabled': linePriceEditingEnabled,
      'line_pricing_readers_endpoint': linePricingReadersEndpoint,
    };
  }

  factory AppConfig.fromJson(Map<String, Object?> json) {
    final mode = AppMode.fromStorage(json['mode']);
    final storedBackupProvider = BackupProvider.fromStorage(
      json['backup_provider'],
    );
    // Respeta la elección persistida, incluidas instalaciones existentes con Drive.
    final backupProvider = mode == AppMode.standalone
        ? storedBackupProvider
        : BackupProvider.none;
    final backupHour =
        _readInt(json['backup_hour']) ?? AppConfig.defaultBackupHour;
    final storedAuthProvider = json['auth_provider'] as String?;
    final storedBusinessName = json['business_name'] as String?;

    return AppConfig(
      mode: mode,
      setupCompleted: json['setup_completed'] == true,
      initialSyncPending:
          mode == AppMode.serverSync && json['initial_sync_pending'] == true,
      // Las instalaciones existentes guardaron el nombre predeterminado
      // anterior. Actualizarlo también al leerlo para los catálogos y reportes.
      businessName:
          storedBusinessName == null ||
              (storedBusinessName == 'Miradent' &&
                  json['business_name_customized'] != true)
          ? AppConfig.defaultBusinessName
          : storedBusinessName,
      businessNameCustomized: json['business_name_customized'] == true,
      userId: json['user_id'] as String? ?? AppConfig.defaultUserId,
      userName: json['user_name'] as String? ?? AppConfig.defaultUserName,
      authProvider:
          storedAuthProvider ?? AppConfig.defaultAuthProviderForMode(mode),
      syncProvider:
          json['sync_provider'] as String? ??
          AppConfig.defaultSyncProviderForMode(mode),
      backupProvider: backupProvider,
      googleUserId: json['google_user_id'] as String?,
      googleUserEmail: json['google_user_email'] as String?,
      backupHour: backupHour.clamp(0, 23).toInt(),
      lastBackupAt: _readDateTime(json['last_backup_at']),
      lastBackupLocalSequence: _readInt(json['last_backup_local_sequence']),
      lastBackupDataRevision: _readInt(json['last_backup_data_revision']),
      // Sin clave se lee como vacío: el pie del catálogo omite la línea de
      // contacto en vez de inventar un teléfono.
      businessPhone: _blankToNull(json['business_phone'] as String?),
      // Una instalacion sin la clave se considera habilitada: el valor por
      // defecto evita que una actualizacion apague la captura sin querer.
      cashEnabled: json['cash_enabled'] != false,
      cashRoundingEnabled: json['cash_rounding_enabled'] == true,
      // Misma regla que `cash_enabled`: sin clave, habilitado.
      bankEnabled: json['bank_enabled'] != false,
      cardPaymentsEnabled:
          json['card_payments_enabled'] == true &&
          json['card_commission_bps'] is int &&
          (json['card_commission_bps'] as int) >= 0 &&
          (json['card_commission_bps'] as int) < 10000,
      cardCommissionBps:
          json['card_commission_bps'] is int &&
              (json['card_commission_bps'] as int) >= 0 &&
              (json['card_commission_bps'] as int) < 10000
          ? json['card_commission_bps'] as int
          : null,
      cardChargeCustomer: json['card_charge_customer'] == true,
      linePriceEditingEnabled: json['line_price_editing_enabled'] == true,
      linePricingReadersEndpoint: _blankToNull(
        json['line_pricing_readers_endpoint'] as String?,
      ),
    );
  }

  static const _sentinel = Object();

  static T _valueOrCurrent<T>(Object? value, T current) {
    if (identical(value, _sentinel)) return current;
    return value as T;
  }

  static int? _readInt(Object? value) {
    if (value is int) return value;
    if (value is num) return value.toInt();
    if (value is String) return int.tryParse(value);
    return null;
  }

  static DateTime? _readDateTime(Object? value) {
    if (value is! String) return null;
    return DateTime.tryParse(value);
  }

  static String? _blankToNull(String? value) {
    if (value == null) return null;
    final trimmed = value.trim();
    return trimmed.isEmpty ? null : trimmed;
  }
}
