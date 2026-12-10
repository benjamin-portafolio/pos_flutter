import 'package:flutter/material.dart';
import 'package:uuid/uuid.dart';
import '../../../../application/commands/customer_cards/customer_loyalty_command_service.dart';
import '../../../../application/commands/customer_cards/redeem_loyalty_points_command.dart';
import '../../../../application/sync/projections/customer_loyalty_store.dart';
import '../../../../application/sync/projections/loyalty_program_projection.dart';
import '../../../../core/di/injection.dart';
import '../../../../domain/customer_cards/loyalty_balance.dart';
import '../../../../domain/customer_cards/loyalty_calculator.dart';

class LoyaltyRedemptionDialog extends StatefulWidget {
  const LoyaltyRedemptionDialog({
    required this.clienteId,
    required this.program,
    super.key,
  });
  final String clienteId;
  final LoyaltyProgramProjection program;
  @override
  State<LoyaltyRedemptionDialog> createState() =>
      _LoyaltyRedemptionDialogState();
}

class _LoyaltyRedemptionDialogState extends State<LoyaltyRedemptionDialog> {
  final _id = const Uuid().v4();
  late final _balance = getIt<CustomerLoyaltyStore>().watchBalance(
    widget.clienteId,
  );
  bool _saving = false;
  String? _error;

  Future<void> _confirm() async {
    if (_saving) return;
    setState(() {
      _saving = true;
      _error = null;
    });
    try {
      await getIt<CustomerLoyaltyCommandService>().redeem(
        RedeemLoyaltyPointsCommand(
          id: _id,
          clienteId: widget.clienteId,
          expectedProgramEventId: widget.program.lastEventId!,
        ),
      );
      if (mounted) Navigator.of(context).pop(true);
    } catch (error) {
      if (mounted) setState(() => _error = error.toString());
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final program = widget.program.program!;
    final cost =
        BigInt.from(program.targetPoints) * LoyaltyCalculator.atomsPerPoint;
    return PopScope(
      canPop: !_saving,
      child: StreamBuilder<LoyaltyBalance>(
        stream: _balance,
        builder: (context, snapshot) {
          final balance = snapshot.data;
          final enough =
              !snapshot.hasError &&
              balance != null &&
              balance.available >= cost;
          return AlertDialog(
            title: const Text('Confirmar canje'),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text('Beneficio: ${program.benefit}'),
                  const SizedBox(height: 16),
                  if (snapshot.hasError)
                    const Text('No se pudieron consultar los puntos.')
                  else if (balance == null)
                    const LinearProgressIndicator()
                  else ...[
                    Text('Saldo disponible: ${balance.availableText} puntos'),
                    Text('Puntos por canjear: ${program.targetPoints}'),
                    if (enough)
                      Text(
                        'Saldo restante: ${LoyaltyCalculator.display(balance.available - cost)} puntos',
                      )
                    else
                      const Text(
                        'Los puntos disponibles ya no alcanzan para este canje.',
                      ),
                  ],
                  const SizedBox(height: 16),
                  const Text('Los puntos se descontarán al confirmar.'),
                  if (_error != null) ...[
                    const SizedBox(height: 12),
                    Text(
                      _error!,
                      style: TextStyle(
                        color: Theme.of(context).colorScheme.error,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: _saving
                    ? null
                    : () => Navigator.of(context).pop(false),
                child: const Text('Cancelar'),
              ),
              FilledButton(
                onPressed: _saving || !enough ? null : _confirm,
                child: Text(_saving ? 'Registrando…' : 'Confirmar canje'),
              ),
            ],
          );
        },
      ),
    );
  }
}
