import '../../../domain/customer_cards/loyalty_program.dart';
import 'sync_projection.dart';

class LoyaltyProgramProjection extends SyncProjection {
  const LoyaltyProgramProjection({
    required super.id,
    required this.program,
    super.active = true,
    super.version = 1,
    super.createdEventId,
    super.lastEventId,
    super.lastServerSequence,
  });
  final LoyaltyProgram? program;
}
