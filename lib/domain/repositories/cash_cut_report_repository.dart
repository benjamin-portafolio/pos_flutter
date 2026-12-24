import '../caja/cash_cut_report.dart';
import '../caja/cash_session.dart';

abstract interface class CashCutReportRepository {
  Future<CashCutReport> load(CashSession session);
}
