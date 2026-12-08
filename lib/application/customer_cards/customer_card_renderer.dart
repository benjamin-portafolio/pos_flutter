import 'dart:typed_data';
import '../../domain/customer_cards/customer_card.dart';
import '../../domain/customer_cards/customer_card_snapshot.dart';

abstract interface class CustomerCardRenderer {
  Future<Uint8List> render(
    CustomerCardSnapshot snapshot,
    List<CustomerCard> cards, {
    bool example = false,
  });
}
