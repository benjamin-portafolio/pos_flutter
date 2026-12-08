import '../../../domain/customer_cards/loyalty_program.dart';
import '../../sync/projections/loyalty_program_projection.dart';

class SaveLoyaltyProgramCommand {
  const SaveLoyaltyProgramCommand({required this.program, required this.base});
  final LoyaltyProgram? program;
  final LoyaltyProgramProjection? base;
}
