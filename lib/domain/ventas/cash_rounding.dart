/// Redondeo al peso más cercano, mitad arriba; siempre sobre centavos enteros.
abstract final class CashRounding {
  static int adjustment(int totalMinor) {
    if (totalMinor < 0 || totalMinor > 9007199254740991) {
      throw const FormatException('Total fuera de rango.');
    }
    final total = BigInt.from(totalMinor);
    final charged =
        ((total + BigInt.from(50)) ~/ BigInt.from(100)) * BigInt.from(100);
    if (charged > BigInt.from(9007199254740991)) {
      throw const FormatException(
        'El total redondeado excede el límite permitido.',
      );
    }
    return (charged - total).toInt();
  }
}
