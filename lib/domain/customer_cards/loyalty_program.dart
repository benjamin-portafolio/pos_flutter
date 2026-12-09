/// Configuración versionada; cálculo y saldo se reconstruyen en el libro de puntos.
class LoyaltyProgram {
  LoyaltyProgram({
    required String name,
    required this.rateMicros,
    required this.targetPoints,
    required String benefit,
  }) : name = name.trim(),
       benefit = benefit.trim() {
    if (this.name.isEmpty ||
        this.name.length > 120 ||
        this.benefit.isEmpty ||
        this.benefit.length > 500 ||
        rateMicros < 1 ||
        rateMicros > maxInteger ||
        targetPoints < 1 ||
        targetPoints > maxInteger) {
      throw const FormatException(
        'Completa nombre, tasa positiva, meta entera positiva y beneficio.',
      );
    }
  }
  static const maxInteger = 9007199254740991;
  final String name, benefit;
  final int rateMicros, targetPoints;
  static int parseRate(String value) {
    final text = value.trim();
    if (!RegExp(r'^\d{1,10}(?:\.\d{1,6})?$').hasMatch(text)) {
      throw const FormatException(
        'La tasa admite hasta seis decimales (usa punto decimal).',
      );
    }
    final parts = text.split('.');
    final n =
        int.parse(parts.first) * 1000000 +
        int.parse((parts.length == 1 ? '' : parts.last).padRight(6, '0'));
    if (n < 1 || n > maxInteger) {
      throw const FormatException('Tasa fuera de rango.');
    }
    return n;
  }

  String get rateText =>
      '${rateMicros ~/ 1000000}.${(rateMicros % 1000000).toString().padLeft(6, '0')}'
          .replaceFirst(RegExp(r'0+$'), '')
          .replaceFirst(RegExp(r'\.$'), '');
  Map<String, Object?> toJson() => {
    'name': name,
    'rate_micros': rateMicros,
    'target_points': targetPoints,
    'benefit': benefit,
  };
  factory LoyaltyProgram.fromJson(Map<String, Object?> j) {
    if (j['name'] is! String ||
        j['benefit'] is! String ||
        j['rate_micros'] is! int ||
        j['target_points'] is! int) {
      throw const FormatException('Programa inválido.');
    }
    return LoyaltyProgram(
      name: j['name'] as String,
      rateMicros: j['rate_micros'] as int,
      targetPoints: j['target_points'] as int,
      benefit: j['benefit'] as String,
    );
  }
}
