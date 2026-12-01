import '../caja/cash_session.dart';

abstract interface class CashRepository {
  /// Incluye las cajas recibidas por sync para consulta, sin permisos de escritura.
  Stream<List<CashSession>> watchSessions();
}

/// Optional optimized local reads; other implementations retain full semantics.
abstract interface class CashSessionReads {
  /// Closed sessions contain frozen totals; movement detail is loaded on demand.
  Stream<List<CashSession>> watchSessionSummaries();
  Stream<List<CashSession>> watchSession(String id);
}

extension CashRepositoryReads on CashRepository {
  Stream<List<CashSession>> watchSessionSummaries() => this is CashSessionReads
      ? (this as CashSessionReads).watchSessionSummaries()
      : watchSessions();
  Stream<List<CashSession>> watchSession(String id) => this is CashSessionReads
      ? (this as CashSessionReads).watchSession(id)
      : watchSessions().map((rows) => rows.where((s) => s.id == id).toList());
}
