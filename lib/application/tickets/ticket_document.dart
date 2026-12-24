/// Datos del dibujo común, sin dependencia de ventas ni de persistencia.
class TicketDocument {
  TicketDocument({
    required this.title,
    this.businessName,
    required this.identifier,
    required this.date,
    this.dateLabel = 'Fecha',
    required this.currency,
    required List<List<String>> itemRows,
    required List<(String, String)> totals,
    List<String> details = const [],
    List<String>? summary,
    this.footer,
    this.showItemHeader = true,
    List<String> itemColumnLabels = const [
      'Producto',
      'P. unit.',
      'Cant.',
      'Importe',
    ],
  }) : itemColumnLabels = List.unmodifiable(itemColumnLabels),
       itemRows = List.unmodifiable(itemRows.map(List<String>.unmodifiable)),
       totals = List.unmodifiable(totals),
       details = List.unmodifiable(details),
       summary = summary == null ? null : List.unmodifiable(summary);

  final String title, identifier, date, dateLabel, currency;

  /// Nombre comercial vigente al preparar el documento para compartir/imprimir.
  final String? businessName;
  final List<String> details;
  final List<String>? summary;
  final List<List<String>> itemRows;
  final List<(String, String)> totals;
  final String? footer;
  final List<String> itemColumnLabels;
  final bool showItemHeader;
}
