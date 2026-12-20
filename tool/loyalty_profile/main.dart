import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:developer';
import 'dart:ui' as ui;

import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:drift/native.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/scheduler.dart';
import 'package:pos_flutter/application/commands/clientes/cliente_command_service.dart';
import 'package:pos_flutter/application/commands/clientes/editar_cliente_command.dart';
import 'package:pos_flutter/application/commands/local_command_context.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/config/app_config_controller.dart';
import 'package:pos_flutter/application/sync/event_processor.dart';
import 'package:pos_flutter/application/sync/handlers/cliente_event_handler.dart';
import 'package:pos_flutter/application/sync/payloads/cliente_actualizado_payload.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/drift/lazy_background_read_connection.dart';
import 'package:pos_flutter/data/local/drift/drift_cliente_projection_store.dart';
import 'package:pos_flutter/data/local/drift/drift_local_event_store.dart';
import 'package:pos_flutter/data/repositories/loyalty_overview_repository_impl.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_overview.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_overview_query.dart';
import 'package:pos_flutter/domain/customer_cards/overview/loyalty_rank_order.dart';
import 'package:pos_flutter/domain/repositories/loyalty_overview_repository.dart';
import 'package:pos_flutter/presentation/pages/gestion_clientes/customer_cards/loyalty_overview_screen.dart';

import 'profile_meter.dart';

const fixtureRoot = String.fromEnvironment('P32_ROOT');
final shell = GlobalKey<_ProfileShellState>();
final network = _NoNetwork();
String profileStage = 'startup';
Map<String, Object?> Function()? liveReport;
void stage(String value) {
  profileStage = value;
  // ignore: avoid_print
  print('P32_STAGE $value');
}

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  if (!kProfileMode || fixtureRoot.isEmpty) {
    throw StateError('Solo profile con P32_ROOT explícito');
  }
  HttpOverrides.global = network;
  registerExtension(
    'ext.pos.p32.status',
    (method, parameters) async => ServiceExtensionResponse.result(
      jsonEncode({'stage': profileStage, ...?liveReport?.call()}),
    ),
  );
  runApp(_ProfileShell(key: shell));
  await SchedulerBinding.instance.endOfFrame;
  try {
    final origin =
        jsonDecode(
              await File('$fixtureRoot/fixture-origin.json').readAsString(),
            )
            as Map;
    if (origin['isolated_fixture'] != true) {
      throw StateError('No es el fixture generado');
    }
    final label = Platform.environment['P32_LABEL'] ?? 'baseline';
    if (!RegExp(r'^[a-z0-9-]+$').hasMatch(label)) {
      throw StateError('Etiqueta inválida');
    }
    final output = Directory('$fixtureRoot/runs/$label');
    if (await output.exists()) {
      throw StateError('Conserva el ensayo previo: ${output.path}');
    }
    await output.create(recursive: true);
    for (final mode in AppMode.values) {
      await _run(mode, output);
    }
    await File('${output.path}/complete.json').writeAsString(
      jsonEncode({'profile': kProfileMode, 'http_attempts': network.attempts}),
    );
    exit(0);
  } catch (error, stack) {
    // ignore: avoid_print
    print('P32_ERROR $error\n$stack');
    exit(1);
  }
}

Future<void> _run(AppMode mode, Directory output) async {
  final file = await File(
    '$fixtureRoot/${mode.storageValue}.sqlite',
  ).copy('${output.path}/${mode.storageValue}.sqlite');
  final queries = _Queries();
  // Mismo helper de conexión que _openConnection, sobre una copia aislada.
  final connection = lazyBackgroundReadConnection(
    () => NativeDatabase.createBackgroundConnection(file),
  );
  final db = AppDatabase.forTesting(
    DatabaseConnection(
      connection.executor.interceptWith(queries),
      streamQueries: connection.streamQueries,
      connectionData: connection.connectionData,
    ),
  );
  final count = await db
      .customSelect('SELECT COUNT(*) n FROM sales WHERE status=\'confirmada\'')
      .getSingle();
  if (count.read<int>('n') != 50000) throw StateError('Volumen incorrecto');
  await db.customStatement('PRAGMA query_only=ON');
  stage('${mode.storageValue}:fingerprint-before');
  final before = await _fingerprint(db);
  final repo = _ObservedRepository(
    LoyaltyOverviewRepositoryImpl(
      db,
      mode: mode,
      clock: () => DateTime(2026, 12, 19, 18),
    ),
  );
  final meter = ProfileMeter()..start();
  liveReport = () =>
      meter.report(ui.PlatformDispatcher.instance.displays.first.refreshRate);
  final heartbeat = <int>[];
  final watch = Stopwatch()..start();
  var previous = watch.elapsedMicroseconds;
  final beat = Timer.periodic(const Duration(milliseconds: 8), (_) {
    final now = watch.elapsedMicroseconds;
    heartbeat.add(now - previous);
    previous = now;
  });
  final errors = <String>[];
  final oldError = FlutterError.onError;
  FlutterError.onError = (details) {
    errors.add(details.toString());
    oldError?.call(details);
  };
  Future<void> measure(
    String name,
    Future<void> Function() action, {
    bool emission = true,
    bool Function()? until,
  }) async {
    final expected = repo.emissions + 1,
        startQueries = queries.selects,
        startBeat = heartbeat.length;
    stage('${mode.storageValue}:$name');
    meter.begin();
    await action();
    if (emission) {
      final timeout = Stopwatch()..start();
      while (repo.emissions < expected || (until != null && !until())) {
        if (timeout.elapsed > const Duration(seconds: 30)) {
          throw StateError(
            'Timeout $name: ${repo.error}, emissions=${repo.emissions}/$expected, query=${repo.lastQuery?.search}, active=${repo.active}',
          );
        }
        await Future<void>.delayed(const Duration(milliseconds: 4));
      }
    }
    await SchedulerBinding.instance.endOfFrame;
    meter.end(
      name,
      details: {
        'foreground_selects': queries.selects - startQueries,
        'heartbeat_max_gap_us': heartbeat
            .skip(startBeat)
            .fold<int>(0, (a, b) => a > b ? a : b),
      },
    );
    await Future<void>.delayed(const Duration(milliseconds: 350));
    if (repo.error != null) throw StateError('${repo.error}');
  }

  try {
    meter.begin();
    await Future<void>.delayed(const Duration(seconds: 2));
    meter.end('idle_control');
    final repeats = int.parse(Platform.environment['P32_REPEATS'] ?? '3');
    for (var repeat = 0; repeat < repeats; repeat++) {
      await measure('open-$repeat', () async {
        shell.currentState!.show(repo);
      });
      await _reveal(const Key('loyalty_search'));
      await measure('phone-outside-page-$repeat', () => _search('00004999'));
      if (repo.last!.ranking.rows.single.position != 5000) {
        throw StateError('Puesto incorrecto');
      }
      await _revealElement(
        (e) =>
            e.widget is Text &&
            (e.widget as Text).data == repo.last!.ranking.rows.single.nombre,
      );
      await _capture(output, '${mode.storageValue}-phone-$repeat');
      await _reveal(const Key('loyalty_search'));
      await measure('rapid-filters-$repeat', () async {
        for (final text in ['0', '00', '000', 'ninguno', '', '00004999']) {
          await _search(text);
          await Future<void>.delayed(const Duration(milliseconds: 12));
        }
      }, until: () => repo.lastQuery?.search == '00004999');
      if (repo.last!.ranking.rows.single.customerId.isEmpty ||
          repo.last!.ranking.rows.single.position != 5000) {
        throw StateError('Filtro obsoleto');
      }
      await _reveal(const Key('loyalty_search'));
      await measure('clear-$repeat', () => _search(''));
      await _revealElement(
        (e) => e.widget is DropdownButtonFormField<LoyaltyRankOrder>,
      );
      final order = _elements()
          .map((e) => e.widget)
          .whereType<DropdownButtonFormField<LoyaltyRankOrder>>()
          .first;
      await measure('order-$repeat', () async {
        order.onChanged!(LoyaltyRankOrder.generatedPoints);
      });
      await _reveal(const Key('loyalty_next'));
      await measure('page-$repeat', () async {
        final button = _elements()
            .map((e) => e.widget)
            .whereType<OutlinedButton>()
            .firstWhere((b) => b.key == const Key('loyalty_next'));
        button.onPressed!();
      });
      await _top();
      final dynamic period = _elements()
          .map((e) => e.widget)
          .whereType<DropdownButton>()
          .firstWhere(
            (b) => b.items!.any(
              (i) =>
                  i.child is Text &&
                  (i.child as Text).data == 'Últimos 30 días',
            ),
          );
      final choice = period.items!
          .firstWhere(
            (i) =>
                i.child is Text && (i.child as Text).data == 'Últimos 30 días',
          )
          .value;
      await measure('period-$repeat', () async {
        Function.apply(period.onChanged as Function, [choice]);
      });
      final refresh = _elements()
          .map((e) => e.widget)
          .whereType<IconButton>()
          .firstWhere((b) => b.tooltip == 'Actualizar lectura local');
      await measure('refresh-$repeat', () async {
        refresh.onPressed!();
      });
      await _reveal(const Key('loyalty_search'));
      await measure('close-during-read-$repeat', () async {
        await _search('cerrar');
        await Future<void>.delayed(const Duration(milliseconds: 12));
        shell.currentState!.hide();
      }, emission: false);
      if (repo.active != 0) throw StateError('Suscripción sin cancelar');
      final emitted = repo.emissions;
      await Future<void>.delayed(const Duration(milliseconds: 700));
      if (repo.emissions != emitted) throw StateError('Entrega tras cerrar');
    }
    await (repo.inner as LoyaltyOverviewRepositoryImpl).waitForPendingReads();
    stage('${mode.storageValue}:fingerprint-after');
    if (!mapEquals(before, await _fingerprint(db))) {
      throw StateError('Escritura durante consulta');
    }
    // Escritura explícita del comando existente, exclusivamente en la copia del fixture.
    await db.customStatement('PRAGMA query_only=OFF');
    final config = AppConfigController(
      AppConfig.initial.copyWith(mode: mode, setupCompleted: true),
    );
    final clients = DriftClienteProjectionStore(db.clienteDao);
    final events = DriftLocalEventStore(
      db: db,
      eventDao: db.eventDao,
      eventRefDao: db.eventRefDao,
      eventProcessor: EventProcessor(
        handlers: {
          ClienteActualizadoPayload.eventType: ClienteEventHandler(
            clients,
          ).applyUpdate,
        },
      ),
      appConfigController: config,
    );
    final commands = ClienteCommandService(
      eventStore: events,
      clienteProjectionStore: clients,
      commandContext: const LocalCommandContext(
        deviceId: 'profile-device',
        userId: 'profile-user',
      ),
    );
    await measure('open-before-reactivity', () async {
      shell.currentState!.show(repo);
    });
    for (var i = 0; i < 3; i++) {
      final customer =
          (await (db.select(db.clientes)
                    ..orderBy([(t) => OrderingTerm.asc(t.nombre)])
                    ..limit(1))
                  .get())
              .single;
      await measure(
        'reactive-command-$i',
        () => commands.editarCliente(
          EditarClienteCommand(
            clienteId: customer.id,
            baseEventId: customer.lastEventId!,
            nombre: 'Cliente 00000 - edición $i',
            telefono: customer.telefono,
          ),
        ),
      );
      if (!repo.last!.ranking.rows.any(
        (r) => r.nombre == 'Cliente 00000 - edición $i',
      )) {
        throw StateError('No se actualizó cliente');
      }
    }
    shell.currentState!.hide();
    await SchedulerBinding.instance.endOfFrame;
    await Future<void>.delayed(const Duration(seconds: 1));
    if (repo.active != 0) throw StateError('Suscripción final');
    await config.dispose();
    final display = ui.PlatformDispatcher.instance.displays.first;
    final view = ui.PlatformDispatcher.instance.views.first;
    final report = {
      'mode': mode.storageValue,
      'profile': kProfileMode,
      'customers': 5000,
      'sales': 50000,
      'database':
          'lazyBackgroundReadConnection -> NativeDatabase.createBackgroundConnection; fixture generado',
      'query_counter_scope':
          'SELECT de UI; los orígenes del worker se cuentan en pruebas interceptables',
      'logical_size': [
        view.physicalSize.width / view.devicePixelRatio,
        view.physicalSize.height / view.devicePixelRatio,
      ],
      'http_attempts': network.attempts,
      'peak_subscriptions': repo.peak,
      'remaining_subscriptions': repo.active,
      'read_only_tables_unchanged': true,
      'flutter_errors': errors,
      ...meter.report(display.refreshRate > 0 ? display.refreshRate : 60),
    };
    await File(
      '${output.path}/${mode.storageValue}.json',
    ).writeAsString(jsonEncode(report));
    // ignore: avoid_print
    print(
      'P32_DONE ${mode.storageValue} frames=${meter.frames.length} ${output.path}',
    );
  } catch (error) {
    await File(
      '${output.path}/${mode.storageValue}-incomplete.json',
    ).writeAsString(
      jsonEncode({
        'incomplete': true,
        'error': error.toString(),
        ...meter.report(
          ui.PlatformDispatcher.instance.displays.first.refreshRate,
        ),
      }),
    );
    rethrow;
  } finally {
    beat.cancel();
    meter.stop();
    FlutterError.onError = oldError;
    shell.currentState!.hide();
    await SchedulerBinding.instance.endOfFrame;
    await (repo.inner as LoyaltyOverviewRepositoryImpl).waitForPendingReads();
    await db.close();
  }
}

Iterable<Element> _elements() sync* {
  final root = WidgetsBinding.instance.rootElement!;
  final found = <Element>[];
  void walk(Element e) {
    found.add(e);
    e.visitChildren(walk);
  }

  walk(root);
  yield* found;
}

Future<void> _top() async {
  _elements()
      .whereType<StatefulElement>()
      .map((e) => e.state)
      .whereType<ScrollableState>()
      .first
      .position
      .jumpTo(0);
  await SchedulerBinding.instance.endOfFrame;
}

Future<void> _reveal(Key key) async {
  await _revealElement((e) => e.widget.key == key);
}

Future<void> _revealElement(bool Function(Element) matches) async {
  await _top();
  for (var i = 0; i < 80; i++) {
    final found = _elements().where(matches).firstOrNull;
    if (found != null) {
      await Scrollable.ensureVisible(found, alignment: .5);
      await SchedulerBinding.instance.endOfFrame;
      return;
    }
    final scroll = _elements()
        .whereType<StatefulElement>()
        .map((e) => e.state)
        .whereType<ScrollableState>()
        .first;
    scroll.position.jumpTo(
      (scroll.position.pixels + 300).clamp(0, scroll.position.maxScrollExtent),
    );
    await SchedulerBinding.instance.endOfFrame;
  }
  throw StateError('No se encontró el control de pantalla');
}

Future<void> _search(String value) async {
  final field = _elements()
      .map((e) => e.widget)
      .whereType<TextField>()
      .firstWhere((t) => t.key == const Key('loyalty_search'));
  field.controller!.value = TextEditingValue(
    text: value,
    selection: TextSelection.collapsed(offset: value.length),
  );
  field.onChanged!(value);
}

Future<void> _capture(Directory output, String name) async {
  final boundary =
      _elements()
              .firstWhere((e) => e.widget.key == const Key('profile-capture'))
              .findRenderObject()!
          as RenderRepaintBoundary;
  final image = await boundary.toImage();
  try {
    final data = (await image.toByteData(format: ui.ImageByteFormat.png))!;
    await File(
      '${output.path}/$name.png',
    ).writeAsBytes(data.buffer.asUint8List());
  } finally {
    image.dispose();
  }
}

// El control de conservación materializa muchas filas; también va al worker,
// fuera de las ventanas medidas, para no inflar el heap de la interfaz.
Future<Map<String, String>> _fingerprint(AppDatabase db) => db
    .computeWithDatabase<Map<String, String>, AppDatabase>(
      connect: AppDatabase.forTesting,
      computation: _contents,
    )
    .timeout(const Duration(seconds: 60));

Future<Map<String, String>> _contents(AppDatabase db) async => {
  for (final t
      in await db
          .customSelect(
            "SELECT name FROM sqlite_master WHERE type='table' ORDER BY name",
          )
          .get())
    t.read<String>('name'): sha256
        .convert(
          utf8.encode(
            jsonEncode(
              (await db
                      .customSelect(
                        'SELECT * FROM "${t.read<String>('name')}" ORDER BY rowid',
                      )
                      .get())
                  .map((r) => r.data)
                  .toList(),
            ),
          ),
        )
        .toString(),
};

class _ProfileShell extends StatefulWidget {
  const _ProfileShell({super.key});
  @override
  State<_ProfileShell> createState() => _ProfileShellState();
}

class _ProfileShellState extends State<_ProfileShell>
    with SingleTickerProviderStateMixin {
  late final AnimationController pulse = AnimationController(
    vsync: this,
    duration: const Duration(seconds: 1),
  )..repeat();
  LoyaltyOverviewRepository? repository;
  Key session = UniqueKey();
  void show(LoyaltyOverviewRepository value) => setState(() {
    repository = value;
    session = UniqueKey();
  });
  void hide() => setState(() => repository = null);
  @override
  void dispose() {
    pulse.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => RepaintBoundary(
    key: const Key('profile-capture'),
    child: MaterialApp(
      debugShowCheckedModeBanner: false,
      home: Stack(
        children: [
          if (repository != null)
            LoyaltyOverviewScreen(key: session, repository: repository)
          else
            const Scaffold(
              body: Center(child: Text('P32 · fixture aislado · profile')),
            ),
          Positioned(
            right: 0,
            bottom: 0,
            child: AnimatedBuilder(
              animation: pulse,
              builder: (context, _) => SizedBox(
                width: 30,
                height: 6,
                child: ColoredBox(
                  color: Colors.blue.withValues(alpha: .3 + .7 * pulse.value),
                ),
              ),
            ),
          ),
        ],
      ),
    ),
  );
}

class _ObservedRepository implements LoyaltyOverviewRepository {
  _ObservedRepository(this.inner);
  final LoyaltyOverviewRepository inner;
  int active = 0, peak = 0, emissions = 0;
  Object? error;
  LoyaltyOverview? last;
  LoyaltyOverviewQuery? lastQuery;
  @override
  Stream<LoyaltyOverview> watchOverview(LoyaltyOverviewQuery query) {
    late StreamController<LoyaltyOverview> output;
    StreamSubscription<LoyaltyOverview>? subscription;
    output = StreamController(
      onListen: () {
        active++;
        if (active > peak) peak = active;
        subscription = inner
            .watchOverview(query)
            .listen(
              (value) {
                last = value;
                lastQuery = query;
                emissions++;
                output.add(value);
              },
              onError: (Object e, StackTrace st) {
                error = e;
                output.addError(e, st);
              },
            );
      },
      onCancel: () async {
        await subscription?.cancel();
        active--;
      },
    );
    return output.stream;
  }
}

class _Queries extends QueryInterceptor {
  int selects = 0;
  @override
  Future<List<Map<String, Object?>>> runSelect(
    QueryExecutor executor,
    String statement,
    List<Object?> args,
  ) {
    selects++;
    return executor.runSelect(statement, args);
  }
}

class _NoNetwork extends HttpOverrides {
  int attempts = 0;
  @override
  HttpClient createHttpClient(SecurityContext? context) {
    attempts++;
    throw StateError('No se permite red en P32');
  }
}
