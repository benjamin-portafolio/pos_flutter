import '../../../domain/customer_cards/customer_card_code.dart';
import '../../../domain/customer_cards/customer_card.dart';
import '../../../domain/customer_cards/customer_card_snapshot.dart';
import 'supplier_json.dart';

class CustomerCardBatchIssuedPayload {
  CustomerCardBatchIssuedPayload({
    required String intentId,
    required this.occurredAtMs,
    required this.snapshot,
    required List<CustomerCard> cards,
  }) : intentId = SupplierJson.uuid(intentId, 'intent_id'),
       cards = List.unmodifiable(cards) {
    if (occurredAtMs < 0 ||
        occurredAtMs > 9007199254740991 ||
        cards.isEmpty ||
        cards.length > 200) {
      throw const FormatException('Cantidad de tarjetas: 1–200.');
    }
    final ids = <String>{}, codes = <String>{};
    for (var i = 0; i < cards.length; i++) {
      final c = cards[i];
      if (SupplierJson.uuid(c.id, 'card.id') != c.id ||
          !CustomerCardCode.isCard(c.code) ||
          c.position != i ||
          !ids.add(c.id) ||
          !codes.add(c.code)) {
        throw const FormatException('Tarjetas duplicadas o inválidas.');
      }
    }
  }
  static const aggregateType = 'customer_card_batch',
      eventType = 'customer_card_batch_issued',
      capability = 'customer_cards_v1',
      shortCodeCapability = 'customer_card_short_codes_v1';
  final String intentId;
  final int occurredAtMs;
  final CustomerCardSnapshot snapshot;
  final List<CustomerCard> cards;
  bool get hasShortCodes =>
      cards.any((c) => c.code.length == CustomerCardCode.digits + 2);
  factory CustomerCardBatchIssuedPayload.fromJson(Map<String, Object?> j) {
    if (j['cards'] is! List ||
        j['occurred_at_ms'] is! int ||
        j['snapshot'] is! Map) {
      throw const FormatException('Lote inválido.');
    }
    return CustomerCardBatchIssuedPayload(
      intentId: SupplierJson.uuid(j['intent_id'], 'intent_id'),
      occurredAtMs: j['occurred_at_ms'] as int,
      snapshot: CustomerCardSnapshot.fromJson(
        Map<String, Object?>.from(j['snapshot'] as Map),
      ),
      cards: (j['cards'] as List).map((v) {
        final c = Map<String, Object?>.from(v as Map);
        if (c['code'] is! String || c['position'] is! int) {
          throw const FormatException('Tarjeta inválida.');
        }
        return CustomerCard(
          id: SupplierJson.uuid(c['id'], 'card.id'),
          code: c['code'] as String,
          position: c['position'] as int,
        );
      }).toList(),
    );
  }
  Map<String, Object?> toJson() => {
    'intent_id': intentId,
    'occurred_at_ms': occurredAtMs,
    'snapshot': snapshot.toJson(),
    'cards': cards.map((c) => c.toJson()).toList(),
  };
}
