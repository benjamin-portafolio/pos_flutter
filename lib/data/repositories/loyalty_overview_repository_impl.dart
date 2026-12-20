import 'dart:async';
import 'dart:isolate';

import '../../application/config/app_config.dart';
import '../../domain/customer_cards/overview/loyalty_overview.dart';
import '../../domain/customer_cards/overview/loyalty_overview_query.dart';
import '../../domain/repositories/loyalty_overview_repository.dart';
import '../local/drift/app_database.dart';
import 'loyalty_overview_read_task.dart';
import 'loyalty_overview_projection.dart';

/// Una suscripción de invalidación, seis orígenes y revisión durable, sin N+1.
/// En server_sync añade una lectura del checkpoint de esta base.
/// La transacción de solo lectura evita combinar generaciones de proyecciones.
/// No importa servicios de red, comandos ni reconstructores de proyecciones.
class LoyaltyOverviewRepositoryImpl implements LoyaltyOverviewRepository {
  LoyaltyOverviewRepositoryImpl(
    this.db, {
    required this.mode,
    DateTime Function()? clock,
  }) : clock = clock ?? DateTime.now;
  final AppDatabase db;

  // Un solo cálculo completo por instancia, revisión y periodo. No conserva
  // filas SQL/payloads, observadores ni workers; vive con el lector de la ruta.
  LoyaltyOverviewReadResult? _cached;

  // Cola débil por base vigente, compartida incluso entre lectores de rutas
  // distintas. No conserva datos, workers ni observadores al terminar.
  static final _readQueues = Expando<Future<void>>('loyalty-overview-reads');

  /// Recrear el lector si el runtime cambia de modo/base/origen.
  final AppMode mode;
  final DateTime Function() clock;

  /// Espera trabajo ya iniciado antes de cerrar la conexión o comprobar recursos.
  /// No instala consultas ni observadores, y no espera las invalidaciones futuras.
  Future<void> waitForPendingReads() async {
    while (true) {
      final pending = _readQueues[db];
      if (pending == null) return;
      await pending;
      if (identical(pending, _readQueues[db])) return;
    }
  }

  @override
  Stream<LoyaltyOverview> watchOverview(LoyaltyOverviewQuery query) {
    late StreamController<LoyaltyOverview> output;
    StreamSubscription<Object?>? changes;
    Timer? timer;
    var disposed = false, reading = false, dirty = false;
    Future<void> refresh() async {
      dirty = true;
      if (reading || disposed) return;
      reading = true;
      try {
        while (dirty && !disposed) {
          dirty = false;
          try {
            final snapshot = await _snapshot(query, () => disposed);
            if (snapshot == null || disposed || dirty) continue;
            output.add(snapshot.overview);
            timer?.cancel();
            final delay = snapshot.nextRefresh.difference(clock());
            timer = Timer(delay.isNegative ? Duration.zero : delay, refresh);
          } catch (error, stack) {
            if (!disposed) output.addError(error, stack);
          }
        }
      } finally {
        reading = false;
      }
    }

    output = StreamController<LoyaltyOverview>(
      onListen: () {
        changes = db
            .customSelect(
              'SELECT 1',
              readsFrom: {
                db.clientes,
                db.sales,
                db.events,
                db.saleAdjustments,
                db.loyaltyMovements,
                db.loyaltyPrograms,
                if (mode == AppMode.serverSync) db.syncCheckpoints,
              },
            )
            .watch()
            .listen((_) => refresh(), onError: output.addError);
      },
      onPause: () => changes?.pause(),
      onResume: () => changes?.resume(),
      onCancel: () async {
        disposed = true;
        timer?.cancel();
        await changes?.cancel();
      },
    );
    return output.stream;
  }

  Future<LoyaltyOverviewReadResult?> _snapshot(
    LoyaltyOverviewQuery query,
    bool Function() cancelled,
  ) {
    final previous = _readQueues[db] ?? Future<void>.value();
    final operation = previous.then<LoyaltyOverviewReadResult?>((_) async {
      if (cancelled()) return null;
      final now = clock().toLocal();
      final window = query.period.resolve(now);
      final stamp = await readLoyaltyOverviewSourceStamp(db);
      var source = _cached;
      final usable =
          source != null &&
          source.sourceStamp != null &&
          source.overview.period.start == window.start &&
          source.overview.period.endExclusive == window.endExclusive &&
          !now.isBefore(source.overview.period.asOf) &&
          now.isBefore(source.nextRefresh) &&
          stamp == source.sourceStamp;
      if (!usable) {
        final task = LoyaltyOverviewReadTask(
          query: LoyaltyOverviewQuery(
            period: query.period,
            pageSize: 0x7fffffffffffffff,
          ),
          mode: mode,
          now: now,
        );
        source = await db
            .computeWithDatabase<LoyaltyOverviewReadResult, AppDatabase>(
              connect: AppDatabase.forTesting,
              computation: task.call,
            );
        _cached = source;
      }
      if (cancelled()) return null;
      final projection = LoyaltyOverviewProjection(source, query, now);
      final value = await Isolate.run(projection.call);
      return cancelled() ? null : value;
    });
    // Un error llega al consumidor sin envenenar consultas posteriores.
    _readQueues[db] = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return operation;
  }
}
