import 'cash_session.dart';
import '../ventas/confirmed_sale.dart';

/// Lectura del corte: efectivo congelado y ventas del intervalo de su terminal.
class CashCutReport {
  CashCutReport({
    required this.session,
    required List<ConfirmedSale> sales,
    required Map<String, String> movementDescriptions,
    List<({String description, int amountMinor})> transferExpenses = const [],
  }) : sales = List.unmodifiable(sales),
       movementDescriptions = Map.unmodifiable(movementDescriptions),
       transferExpenses = List.unmodifiable(transferExpenses);
  final CashSession session;
  final List<ConfirmedSale> sales;
  final Map<String, String> movementDescriptions;
  final List<({String description, int amountMinor})> transferExpenses;
}
