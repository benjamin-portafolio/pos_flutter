import 'dart:convert';

/// Verificador local; nunca contiene la contraseña ni viaja en eventos.
class ReportsPasswordCredential {
  ReportsPasswordCredential({required List<int> salt, required List<int> hash})
    : salt = List.unmodifiable(salt),
      hash = List.unmodifiable(hash) {
    if (salt.length != 16 || hash.length != 32) {
      throw const FormatException('Verificador de Informes inválido.');
    }
  }

  static const iterations = 600000;
  final List<int> salt;
  final List<int> hash;

  Map<String, Object?> toJson() => {
    'algorithm': 'pbkdf2-hmac-sha256',
    'iterations': iterations,
    'salt': base64Encode(salt),
    'hash': base64Encode(hash),
  };

  factory ReportsPasswordCredential.fromJson(Map<String, Object?> json) {
    if (json['algorithm'] != 'pbkdf2-hmac-sha256' ||
        json['iterations'] != iterations ||
        json['salt'] is! String ||
        json['hash'] is! String) {
      throw const FormatException('Verificador de Informes incompatible.');
    }
    return ReportsPasswordCredential(
      salt: base64Decode(json['salt'] as String),
      hash: base64Decode(json['hash'] as String),
    );
  }
}
