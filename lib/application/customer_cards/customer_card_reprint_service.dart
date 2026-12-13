import 'package:pdf/pdf.dart';
import '../../domain/customer_cards/customer_card_snapshot.dart';
import '../../domain/repositories/customer_card_repository.dart';
import '../barcode_printing/barcode_print_document.dart';
import 'customer_card_renderer.dart';

/// Exportación de una tarjeta existente; no emite códigos ni modifica el lote.
class CustomerCardReprintService {
  const CustomerCardReprintService({
    required this.repository,
    required this.renderer,
  });

  final CustomerCardRepository repository;
  final CustomerCardRenderer renderer;

  Future<BarcodePrintDocument> render({
    required String clienteId,
    required String cardId,
    required String paper,
  }) async {
    final cards = await repository.watchAssignedCards(clienteId).first;
    final selected = cards.where((c) => c.card.id == cardId).firstOrNull;
    if (selected == null || !selected.canReprint) {
      throw StateError('La tarjeta ya no está disponible para este cliente.');
    }
    final original = selected.snapshot;
    final snapshot = CustomerCardSnapshot(
      businessName: original.businessName,
      paper: paper,
      layoutVersion: original.layoutVersion,
      title: original.title,
      message: original.message,
    );
    final bytes = await renderer.render(snapshot, [selected.card]);
    final current = (await repository.watchAssignedCards(clienteId).first)
        .where((c) => c.card.id == cardId)
        .firstOrNull;
    if (current == null ||
        !current.canReprint ||
        current.card.code != selected.card.code ||
        current.batchId != selected.batchId ||
        current.issuedEventId != selected.issuedEventId ||
        current.assignmentEventId != selected.assignmentEventId) {
      throw StateError('La tarjeta cambió. Vuelve a consultar al cliente.');
    }
    return BarcodePrintDocument(
      bytes: bytes,
      pages: 1,
      codes: 1,
      categories: const [],
      paper: paper == 'a4' ? PdfPageFormat.a4 : PdfPageFormat.letter,
      columns: 2,
    );
  }
}
