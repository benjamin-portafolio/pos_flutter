import 'dart:async';

import 'package:flutter/material.dart';

import '../../../../core/di/injection.dart';
import '../../../../domain/clientes/cliente.dart';
import '../../../../domain/customer_cards/overview/loyalty_customer_rank.dart';
import '../../../../domain/customer_cards/overview/loyalty_overview.dart';
import '../../../../domain/customer_cards/overview/loyalty_overview_query.dart';
import '../../../../domain/customer_cards/overview/loyalty_period.dart';
import '../../../../domain/customer_cards/overview/loyalty_rank_order.dart';
import '../../../../domain/repositories/loyalty_overview_repository.dart';
import '../cliente_account_screen.dart';
import 'loyalty_program_screen.dart';
import 'overview/loyalty_overview_ranking.dart';
import 'overview/loyalty_overview_summary.dart';

class LoyaltyOverviewScreen extends StatefulWidget {
  const LoyaltyOverviewScreen({this.repository, super.key});
  final LoyaltyOverviewRepository? repository;

  @override
  State<LoyaltyOverviewScreen> createState() => _LoyaltyOverviewScreenState();
}

class _LoyaltyOverviewScreenState extends State<LoyaltyOverviewScreen> {
  late LoyaltyOverviewRepository _repository;
  final _search = TextEditingController();
  StreamSubscription<LoyaltyOverview>? _subscription;
  Future<void> _cancellation = Future<void>.value();
  LoyaltyOverviewQuery _query = LoyaltyOverviewQuery();
  LoyaltyOverview? _overview;
  bool _failed = false;
  int _generation = 0;
  _PeriodChoice _period = _PeriodChoice.month;

  @override
  void initState() {
    super.initState();
    _repository = widget.repository ?? getIt<LoyaltyOverviewRepository>();
    unawaited(_listen());
  }

  @override
  void didUpdateWidget(covariant LoyaltyOverviewScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.repository != widget.repository) {
      _repository = widget.repository ?? getIt<LoyaltyOverviewRepository>();
      unawaited(_listen());
    }
  }

  Future<void> _listen() async {
    final generation = ++_generation;
    final previous = _subscription;
    _subscription = null;
    setState(() {
      _overview = null;
      _failed = false;
    });
    try {
      _cancellation = _cancellation.then(
        (_) => previous?.cancel(),
        onError: (Object _, StackTrace stack) => previous?.cancel(),
      );
      await _cancellation;
      if (!mounted || generation != _generation) return;
      _subscription = _repository
          .watchOverview(_query)
          .listen(
            (value) {
              if (!mounted || generation != _generation) return;
              final page = value.ranking;
              // Reactividad: si desaparece la última página, pedir la última válida
              // al repositorio, conservando filtros y sin filtrar/ordenar filas aquí.
              final last = page.totalFiltered == 0
                  ? 0
                  : (page.totalFiltered - 1) ~/ page.pageSize;
              if (page.page > last) {
                _replace(_query.atPage(last));
                return;
              }
              setState(() {
                _overview = value;
                _failed = false;
              });
            },
            onError: (Object error, StackTrace stack) {
              if (!mounted || generation != _generation) return;
              setState(() {
                _overview = null;
                _failed = true;
              });
            },
          );
    } catch (_) {
      if (mounted && generation == _generation) {
        setState(() => _failed = true);
      }
    }
  }

  void _replace(LoyaltyOverviewQuery query) {
    _query = query;
    unawaited(_listen());
  }

  Future<void> _selectPeriod(_PeriodChoice choice) async {
    final LoyaltyPeriod selected;
    switch (choice) {
      case _PeriodChoice.month:
        selected = const LoyaltyPeriod.thisMonth();
      case _PeriodChoice.today:
        selected = const LoyaltyPeriod.today();
      case _PeriodChoice.last30:
        selected = const LoyaltyPeriod.last30Days();
      case _PeriodChoice.custom:
        final now = DateTime.now();
        final dates = await showDateRangePicker(
          context: context,
          firstDate: DateTime(1900),
          lastDate: DateTime(now.year, now.month, now.day),
          helpText: 'Selecciona el periodo',
          initialDateRange: _query.period.firstDay == null
              ? null
              : DateTimeRange(
                  start: _query.period.firstDay!,
                  end: _query.period.lastDay!,
                ),
        );
        if (!mounted) return;
        if (dates == null) {
          return;
        }
        selected = LoyaltyPeriod.custom(
          firstDay: dates.start,
          lastDay: dates.end,
        );
    }
    setState(() => _period = choice);
    _replace(_query.withFilters(period: selected));
  }

  void _open(LoyaltyCustomerRank row) {
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => ClienteAccountScreen(
          cliente: Cliente(
            id: row.customerId,
            nombre: row.nombre,
            telefono: row.telefono,
          ),
        ),
      ),
    );
  }

  @override
  void dispose() {
    _generation++;
    unawaited(_subscription?.cancel());
    _search.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final overview = _overview;
    return Scaffold(
      appBar: AppBar(
        toolbarHeight: MediaQuery.textScalerOf(context).scale(kToolbarHeight),
        title: const Text('Resumen de puntos', maxLines: 2),
        actions: [
          IconButton(
            tooltip: 'Actualizar lectura local',
            onPressed: () => unawaited(_listen()),
            icon: const Icon(Icons.refresh),
          ),
        ],
      ),
      body: SafeArea(
        child: ListView(
          padding: const EdgeInsets.all(16),
          children: [
            if (overview != null) ...[
              Text(
                overview.program?.name ?? 'Programa sin configurar',
                style: Theme.of(context).textTheme.headlineSmall,
              ),
              if (overview.program != null) ...[
                Text('Meta vigente: ${overview.program!.targetPoints} puntos'),
                Text('Beneficio: ${overview.program!.benefit}'),
              ] else
                const Text('Se conservan la historia y los saldos conocidos.'),
            ],
            Align(
              alignment: Alignment.centerLeft,
              child: OutlinedButton.icon(
                onPressed: () => Navigator.of(context).push(
                  MaterialPageRoute<void>(
                    builder: (_) => const LoyaltyProgramScreen(),
                  ),
                ),
                icon: const Icon(Icons.settings_outlined),
                label: const Text('Configurar programa'),
              ),
            ),
            const SizedBox(height: 12),
            InputDecorator(
              decoration: const InputDecoration(
                labelText: 'Periodo seleccionado',
                border: OutlineInputBorder(),
              ),
              child: DropdownButtonHideUnderline(
                child: DropdownButton<_PeriodChoice>(
                  value: _period,
                  isExpanded: true,
                  isDense: true,
                  items: [
                    for (final choice in _PeriodChoice.values)
                      DropdownMenuItem(
                        value: choice,
                        child: Text(choice.label),
                      ),
                  ],
                  onChanged: (choice) {
                    if (choice != null) unawaited(_selectPeriod(choice));
                  },
                ),
              ),
            ),
            if (_period == _PeriodChoice.custom)
              TextButton(
                onPressed: () => unawaited(_selectPeriod(_PeriodChoice.custom)),
                child: const Text('Cambiar fechas'),
              ),
            const SizedBox(height: 16),
            if (overview != null) LoyaltyOverviewSummary(overview: overview),
            const SizedBox(height: 24),
            Text(
              'Ranking de clientes',
              style: Theme.of(context).textTheme.titleLarge,
            ),
            const Text(
              'Compras e importes del periodo; puntos disponibles actuales. El puesto es global antes de buscar.',
            ),
            const SizedBox(height: 12),
            DropdownButtonFormField<LoyaltyRankOrder>(
              initialValue: _query.order,
              isExpanded: true,
              decoration: const InputDecoration(
                labelText: 'Orden del ranking',
                border: OutlineInputBorder(),
              ),
              items: const [
                DropdownMenuItem(
                  value: LoyaltyRankOrder.purchases,
                  child: Text('Más compras'),
                ),
                DropdownMenuItem(
                  value: LoyaltyRankOrder.netAmount,
                  child: Text('Mayor importe neto'),
                ),
                DropdownMenuItem(
                  value: LoyaltyRankOrder.generatedPoints,
                  child: Text('Más puntos generados'),
                ),
              ],
              onChanged: (order) {
                if (order != null) _replace(_query.withFilters(order: order));
              },
            ),
            const SizedBox(height: 12),
            const Text('Buscar clientes por nombre o teléfono'),
            const SizedBox(height: 8),
            TextField(
              key: const Key('loyalty_search'),
              controller: _search,
              decoration: InputDecoration(
                labelText: 'Nombre o teléfono',
                prefixIcon: const Icon(Icons.search),
                border: const OutlineInputBorder(),
                suffixIcon: _search.text.isEmpty
                    ? null
                    : IconButton(
                        tooltip: 'Limpiar búsqueda',
                        onPressed: () {
                          _search.clear();
                          _replace(_query.withFilters(search: ''));
                        },
                        icon: const Icon(Icons.clear),
                      ),
              ),
              onChanged: (text) => _replace(_query.withFilters(search: text)),
            ),
            if (_failed)
              Padding(
                padding: const EdgeInsets.symmetric(vertical: 24),
                child: Column(
                  children: [
                    Semantics(
                      liveRegion: true,
                      child: Text('No se pudo cargar el resumen de puntos.'),
                    ),
                    FilledButton(
                      onPressed: () => unawaited(_listen()),
                      child: const Text('Reintentar'),
                    ),
                  ],
                ),
              )
            else if (overview == null)
              const Padding(
                padding: EdgeInsets.all(24),
                child: Center(
                  child: CircularProgressIndicator(
                    semanticsLabel: 'Cargando resumen de puntos',
                  ),
                ),
              )
            else
              LoyaltyOverviewRanking(
                overview: overview,
                order: _query.order,
                searching: _query.search.trim().isNotEmpty,
                onOpen: _open,
                onPage: (page) => _replace(_query.atPage(page)),
              ),
          ],
        ),
      ),
    );
  }
}

enum _PeriodChoice {
  month('Este mes'),
  today('Hoy'),
  last30('Últimos 30 días'),
  custom('Personalizado');

  const _PeriodChoice(this.label);
  final String label;
}
