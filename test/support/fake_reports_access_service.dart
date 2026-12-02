import 'dart:async';
import 'package:pos_flutter/application/reports/reports_access_service.dart';

class FakeReportsAccessService implements ReportsAccessService {
  String? password;
  bool failRead = false;
  bool failWrite = false;
  Completer<bool>? pendingCheck;
  int checks = 0;

  @override
  Future<bool> isEnabled() async {
    if (failRead) throw StateError('read');
    return password != null;
  }

  @override
  Future<bool> verifyPassword(String input) async {
    checks++;
    if (failRead) throw StateError('read');
    return pendingCheck == null
        ? input == password
        : await pendingCheck!.future;
  }

  @override
  Future<void> setPassword(String next, {String? currentPassword}) async {
    if (failWrite) throw StateError('write');
    if (password != null && password != currentPassword) {
      throw ArgumentError('La contraseña actual es incorrecta.');
    }
    password = next;
  }

  @override
  Future<void> removePassword(String currentPassword) async {
    if (failWrite) throw StateError('write');
    if (password != currentPassword) {
      throw ArgumentError('La contraseña actual es incorrecta.');
    }
    password = null;
  }
}
