/// Diseño congelado; los cambios de AppConfig solo afectan lotes nuevos.
class CustomerCardSnapshot {
  CustomerCardSnapshot({
    required String businessName,
    required this.paper,
    this.layoutVersion = 1,
    this.title = titleV1,
    this.message = messageV1,
  }) : businessName = businessName.trim() {
    if (this.businessName.isEmpty ||
        this.businessName.length > 160 ||
        !['letter', 'a4'].contains(paper) ||
        layoutVersion != 1 ||
        title != titleV1 ||
        message != messageV1) {
      throw const FormatException(
        'Diseño de tarjetas inválido o no soportado.',
      );
    }
  }
  static const titleV1 = 'Tarjeta de cliente frecuente';
  static const messageV1 = 'Presenta esta tarjeta en cada compra';
  final String businessName, paper, title, message;
  final int layoutVersion;
  Map<String, Object?> toJson() => {
    'business_name': businessName,
    'paper': paper,
    'layout_version': layoutVersion,
    'title': title,
    'message': message,
  };
  factory CustomerCardSnapshot.fromJson(Map<String, Object?> j) {
    if (j['business_name'] is! String ||
        j['paper'] is! String ||
        j['layout_version'] is! int ||
        j['title'] is! String ||
        j['message'] is! String) {
      throw const FormatException('Snapshot incompleto.');
    }
    return CustomerCardSnapshot(
      businessName: j['business_name'] as String,
      paper: j['paper'] as String,
      layoutVersion: j['layout_version'] as int,
      title: j['title'] as String,
      message: j['message'] as String,
    );
  }
}
