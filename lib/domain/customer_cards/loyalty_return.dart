import 'loyalty_return_line.dart';

class LoyaltyReturn {
  const LoyaltyReturn(this.eventId, this.lines);
  final String eventId;
  final List<LoyaltyReturnLine> lines;
}
