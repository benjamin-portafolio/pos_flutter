import 'package:drift/drift.dart';
import 'common_fields.dart';
import 'sales.dart';
import '../card_payment_schema.dart';
import '../cash_rounding_schema.dart';

/// Pago íntegro e inmutable. CommonFields identifica y audita la confirmación.
@DataClassName('SalePaymentRow')
class SalePayments extends Table with CommonFields {
  /// Una sola confirmación de pago directo por venta, incluso con otro event_id.
  TextColumn get saleId =>
      text().unique().references(Sales, #id, onDelete: KeyAction.restrict)();

  /// Importe aplicado al pago, excluyendo el cambio.
  IntColumn get amountMinor => integer()();

  /// Método real del pago directo; los pagos históricos son efectivo.
  TextColumn get method => text().withDefault(const Constant('cash'))();

  /// Referencia descriptiva opcional, normalizada al confirmar.
  TextColumn get reference => text().nullable()();

  /// Importe recibido por el método indicado.
  IntColumn get receivedMinor => integer()();

  /// Efectivo que se devuelve al cliente.
  IntColumn get changeMinor => integer()();

  /// Moneda del pago. Este flujo opera en MXN.
  TextColumn get currency => text()();

  /// Snapshot tipado de comisión, cargo y neto. NULL en pagos anteriores.
  TextColumn get cardPaymentJson => text().nullable()();

  /// Diferencia histórica contra el total original; NULL si no se aplicó redondeo.
  IntColumn get cashRoundingMinor => integer().nullable()();

  @override
  Set<Column> get primaryKey => {id};
  @override
  List<String> get customConstraints => [
    'CHECK($cashRoundingAmountCheck)',
    'CHECK($cashRoundingCheck)',
    'CHECK($cashRoundingChangeCheck)',
    "CHECK(currency = 'MXN')",
    'CHECK($cardPaymentMethodCheck)',
    "CHECK(method <> 'transfer' OR (received_minor = amount_minor AND change_minor = 0))",
    "CHECK(reference IS NULL OR length(reference) <= 500)",
  ];
}
