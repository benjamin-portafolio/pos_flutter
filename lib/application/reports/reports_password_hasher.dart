import 'dart:math';

import 'package:cryptography/cryptography.dart';
import 'package:flutter/foundation.dart';

import 'reports_password_credential.dart';

class ReportsPasswordHasher {
  Future<ReportsPasswordCredential> create(String password) async {
    final random = Random.secure();
    final salt = List<int>.generate(16, (_) => random.nextInt(256));
    return ReportsPasswordCredential(
      salt: salt,
      hash: await compute(_derive, (password, salt)),
    );
  }

  Future<bool> verify(
    String password,
    ReportsPasswordCredential credential,
  ) async {
    final actual = await compute(_derive, (password, credential.salt));
    var difference = 0;
    for (var i = 0; i < actual.length; i++) {
      difference |= actual[i] ^ credential.hash[i];
    }
    return difference == 0;
  }
}

Future<List<int>> _derive((String, List<int>) input) async {
  final key = await Pbkdf2(
    macAlgorithm: Hmac.sha256(),
    iterations: ReportsPasswordCredential.iterations,
    bits: 256,
  ).deriveKeyFromPassword(password: input.$1, nonce: input.$2);
  return key.extractBytes();
}
