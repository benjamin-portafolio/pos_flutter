import 'package:flutter_test/flutter_test.dart';
import 'package:pos_flutter/application/reports/reports_access_service.dart';
import 'package:pos_flutter/application/reports/reports_access_store.dart';
import 'package:pos_flutter/application/reports/reports_password_credential.dart';
import 'package:pos_flutter/application/reports/reports_password_hasher.dart';

void main() {
  test(
    'activa, cambia y quita; requiere contraseña actual y conserva espacios',
    () async {
      final store = _Store();
      final service = ReportsAccessService(store: store, hasher: _Hasher());
      expect(await service.isEnabled(), isFalse);
      await expectLater(service.setPassword('  '), throwsArgumentError);
      expect(store.writes, 0);
      await service.setPassword(' clave ');
      expect(await service.isEnabled(), isTrue);
      expect(await service.verifyPassword('clave'), isFalse);
      expect(await service.verifyPassword(' clave '), isTrue);
      await expectLater(service.setPassword('nueva'), throwsArgumentError);
      await expectLater(
        service.removePassword('incorrecta'),
        throwsArgumentError,
      );
      expect(store.writes, 1);
      await service.setPassword('nueva', currentPassword: ' clave ');
      expect(await service.verifyPassword(' clave '), isFalse);
      expect(await service.verifyPassword('nueva'), isTrue);
      await service.removePassword('nueva');
      expect(await service.isEnabled(), isFalse);
      await service.setPassword('otra');
      expect(await service.verifyPassword('otra'), isTrue);
    },
  );

  test(
    'errores de lectura/escritura se propagan sin desbloquear ni cambiar estado',
    () async {
      final store = _Store();
      final service = ReportsAccessService(store: store, hasher: _Hasher());
      await service.setPassword('clave');
      store.failWrite = true;
      await expectLater(service.removePassword('clave'), throwsStateError);
      expect(await service.isEnabled(), isTrue);
      expect(await service.verifyPassword('clave'), isTrue);
      store.failRead = true;
      await expectLater(service.isEnabled(), throwsStateError);
      await expectLater(service.verifyPassword('clave'), throwsStateError);
    },
  );

  test(
    'PBKDF2 coincide con vector independiente, Unicode y espacios',
    () async {
      // Calculado con hashlib.pbkdf2_hmac de Python, SHA256, 600000, 32 bytes.
      final credential = ReportsPasswordCredential(
        salt: List.generate(16, (i) => i),
        hash: [
          30,
          215,
          240,
          182,
          110,
          75,
          144,
          28,
          216,
          17,
          34,
          141,
          26,
          145,
          68,
          44,
          168,
          253,
          134,
          20,
          38,
          157,
          40,
          74,
          28,
          207,
          70,
          216,
          159,
          254,
          2,
          131,
        ],
      );
      final hasher = ReportsPasswordHasher();
      expect(await hasher.verify(' contraseña 🔑 ', credential), isTrue);
      expect(await hasher.verify('contraseña 🔑', credential), isFalse);
      final first = await hasher.create('clave');
      final second = await hasher.create('clave');
      expect(first.salt, isNot(second.salt));
      expect(first.hash, isNot(second.hash));
      expect(await hasher.verify('clave', first), isTrue);
    },
  );
}

class _Store implements ReportsAccessStore {
  ReportsPasswordCredential? credential;
  int writes = 0;
  bool failRead = false, failWrite = false;
  @override
  Future<ReportsPasswordCredential?> read() async {
    if (failRead) throw StateError('read');
    return credential;
  }

  @override
  Future<void> write(ReportsPasswordCredential? next) async {
    if (failWrite) throw StateError('write');
    credential = next;
    writes++;
  }
}

class _Hasher extends ReportsPasswordHasher {
  final passwords = <ReportsPasswordCredential, String>{};
  @override
  Future<ReportsPasswordCredential> create(String password) async {
    final credential = ReportsPasswordCredential(
      salt: List.filled(16, 1),
      hash: List.filled(32, 2),
    );
    passwords[credential] = password;
    return credential;
  }

  @override
  Future<bool> verify(
    String password,
    ReportsPasswordCredential credential,
  ) async => passwords[credential] == password;
}
