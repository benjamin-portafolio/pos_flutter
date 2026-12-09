import 'package:flutter/material.dart';
import '../../../../core/di/injection.dart';
import '../../../../application/commands/customer_cards/customer_card_command_service.dart';
import '../../../../application/commands/customer_cards/save_loyalty_program_command.dart';
import '../../../../application/sync/projections/customer_card_store.dart';
import '../../../../application/sync/projections/loyalty_program_projection.dart';
import '../../../../domain/customer_cards/loyalty_program.dart';

class LoyaltyProgramScreen extends StatefulWidget {
  const LoyaltyProgramScreen({super.key});
  @override
  State<LoyaltyProgramScreen> createState() => _LoyaltyProgramScreenState();
}

class _LoyaltyProgramScreenState extends State<LoyaltyProgramScreen> {
  final name = TextEditingController(),
      rate = TextEditingController(),
      target = TextEditingController(),
      benefit = TextEditingController();
  LoyaltyProgramProjection? base;
  bool loading = true, busy = false;
  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final p = await getIt<CustomerCardStore>().program();
      if (!mounted) return;
      base = p;
      name.text = p?.program?.name ?? '';
      rate.text = p?.program?.rateText ?? '';
      target.text = p?.program?.targetPoints.toString() ?? '';
      benefit.text = p?.program?.benefit ?? '';
      setState(() => loading = false);
    } catch (e) {
      if (mounted) {
        setState(() => loading = false);
        _message('$e');
      }
    }
  }

  void _message(String text) =>
      ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(text)));
  Future<void> _save(bool clear) async {
    if (busy) return;
    setState(() => busy = true);
    try {
      final p = clear
          ? null
          : LoyaltyProgram(
              name: name.text,
              rateMicros: LoyaltyProgram.parseRate(rate.text),
              targetPoints: int.tryParse(target.text.trim()) ?? 0,
              benefit: benefit.text,
            );
      await getIt<CustomerCardCommandService>().saveProgram(
        SaveLoyaltyProgramCommand(program: p, base: base),
      );
      if (mounted) {
        _message('Configuración guardada. Todavía no se otorgan puntos.');
        await _load();
      }
    } catch (e) {
      if (mounted) _message('$e');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  @override
  void dispose() {
    name.dispose();
    rate.dispose();
    target.dispose();
    benefit.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Programa de puntos')),
    body: loading
        ? const Center(child: CircularProgressIndicator())
        : ListView(
            padding: const EdgeInsets.all(16),
            children: [
              const Text(
                'Las compras identificadas acumulan puntos sobre su margen estándar histórico. Crédito: puntos pendientes hasta liquidar. Generar tarjetas no exige configurar el programa.',
              ),
              Text(
                base?.program == null
                    ? 'Sin configurar'
                    : 'Configurado · versión ${base!.version}',
              ),
              const SizedBox(height: 16),
              TextField(
                controller: name,
                maxLength: 120,
                decoration: const InputDecoration(
                  labelText: 'Nombre del programa',
                ),
              ),
              TextField(
                controller: rate,
                keyboardType: const TextInputType.numberWithOptions(
                  decimal: true,
                ),
                decoration: const InputDecoration(
                  labelText:
                      'Puntos por cada peso de margen estándar histórico',
                  helperText:
                      'Tasa de acumulación: positiva, hasta 6 decimales con punto.',
                ),
              ),
              TextField(
                controller: target,
                keyboardType: TextInputType.number,
                decoration: const InputDecoration(
                  labelText: 'Meta de puntos para obtener un beneficio',
                  helperText:
                      'Cantidad entera positiva; independiente de la tasa.',
                ),
              ),
              TextField(
                controller: benefit,
                maxLength: 500,
                maxLines: 3,
                decoration: const InputDecoration(
                  labelText: 'Descripción del beneficio',
                ),
              ),
              const SizedBox(height: 16),
              FilledButton(
                onPressed: busy ? null : () => _save(false),
                child: const Text('Guardar configuración'),
              ),
              OutlinedButton(
                onPressed: busy ? null : () => _save(true),
                child: const Text('Conservar sin configurar'),
              ),
            ],
          ),
  );
}
