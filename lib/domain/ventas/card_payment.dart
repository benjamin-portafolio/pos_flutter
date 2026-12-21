/// Snapshot inmutable del cobro. Importes en centavos y tasa en puntos base.
/// Un punto base equivale a 0.01 %. Redondeo al centavo más cercano, mitad arriba.
class CardPayment {
  CardPayment._(
    this.commissionBps,
    this.chargeCustomer,
    this.chargedMinor,
    this.feeMinor,
    this.netMinor,
  );

  factory CardPayment.calculate({
    required int saleMinor,
    required int commissionBps,
    required bool chargeCustomer,
  }) {
    if (saleMinor < 0 ||
        saleMinor > maxMinor ||
        commissionBps < 0 ||
        commissionBps >= 10000) {
      throw const FormatException('Importe o comisión de tarjeta inválidos.');
    }
    final base = BigInt.from(10000);
    int rounded(BigInt numerator, BigInt denominator) {
      final result =
          (numerator * BigInt.two + denominator) ~/ (denominator * BigInt.two);
      if (result > BigInt.from(maxMinor)) {
        throw const FormatException(
          'El cobro con tarjeta excede el límite permitido.',
        );
      }
      return result.toInt();
    }

    final charged = chargeCustomer
        ? rounded(
            BigInt.from(saleMinor) * base,
            base - BigInt.from(commissionBps),
          )
        : saleMinor;
    final fee = rounded(
      BigInt.from(charged) * BigInt.from(commissionBps),
      base,
    );
    return CardPayment._(
      commissionBps,
      chargeCustomer,
      charged,
      fee,
      charged - fee,
    );
  }
  static const maxMinor = 9007199254740991;
  final int commissionBps, chargedMinor, feeMinor, netMinor;
  final bool chargeCustomer;
  Map<String, Object?> toJson() => {
    'commission_bps': commissionBps,
    'charge_customer': chargeCustomer,
    'charged_minor': chargedMinor,
    'fee_minor': feeMinor,
    'net_minor': netMinor,
  };
  factory CardPayment.fromJson(Map<String, Object?> json, int saleMinor) {
    if (json['commission_bps'] is! int || json['charge_customer'] is! bool) {
      throw const FormatException('Configuración de tarjeta inválida.');
    }
    final result = CardPayment.calculate(
      saleMinor: saleMinor,
      commissionBps: json['commission_bps'] as int,
      chargeCustomer: json['charge_customer'] as bool,
    );
    for (final entry in result.toJson().entries) {
      if (json[entry.key] != entry.value) {
        throw const FormatException('Desglose de tarjeta inconsistente.');
      }
    }
    return result;
  }
}
