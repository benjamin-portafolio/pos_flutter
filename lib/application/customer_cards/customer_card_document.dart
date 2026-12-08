import 'dart:typed_data';

class CustomerCardDocument {
  CustomerCardDocument({
    required this.exportId,
    required this.batchId,
    required Uint8List bytes,
    required this.hash,
    required this.isOriginal,
  }) : bytes = Uint8List.fromList(bytes).asUnmodifiableView();
  final String exportId, batchId, hash;
  final Uint8List bytes;
  final bool isOriginal;
  String get reference => 'sqlite:customer_card_documents/$exportId';
}
