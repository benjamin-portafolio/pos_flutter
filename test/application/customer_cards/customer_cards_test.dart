import '../../support/historical_line_pricing_schema.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:pos_flutter/application/sync/exceptions/sync_push_exception.dart';
import 'package:pos_flutter/application/sync/payloads/customer_card_batch_issued_payload.dart';
import 'package:pos_flutter/data/local/recovery/sqlite_baseline_bootstrap_installer.dart';
import 'package:pos_flutter/application/recovery/recovery_json.dart';
import 'package:flutter/services.dart';
import 'package:pos_flutter/data/local/config/app_config_file_store.dart';
import 'package:pos_flutter/data/local/backup/database_snapshot_service.dart';
import 'package:pos_flutter/data/local/backup/database_restore_service.dart';
import 'package:pos_flutter/data/local/backup/database_state_reader.dart';
import 'package:pos_flutter/data/local/drift/drift_customer_card_store.dart';
import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:drift/native.dart';
import 'package:drift/drift.dart' show Value;
import 'package:flutter_test/flutter_test.dart';
import 'package:uuid/uuid.dart';
import 'package:sqlite3/sqlite3.dart' as sql;
import 'package:pos_flutter/application/commands/customer_cards/customer_card_command_service.dart';
import 'package:pos_flutter/application/commands/customer_cards/issue_customer_cards_command.dart';
import 'package:pos_flutter/application/commands/customer_cards/save_loyalty_program_command.dart';
import 'package:pos_flutter/application/config/app_config.dart';
import 'package:pos_flutter/application/sync/supplier_replenishment_availability.dart';
import 'package:pos_flutter/application/sync/sync_endpoint_config.dart';
import 'package:pos_flutter/application/sync/sync_capability_store.dart';
import 'package:pos_flutter/application/sync/handlers/customer_card_event_handler.dart';
import 'package:pos_flutter/data/local/customer_cards/customer_card_pdf.dart';
import 'package:pos_flutter/data/local/customer_cards/drift_customer_card_documents.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/drift/offer_pricing_schema.dart';
import 'package:pos_flutter/data/local/drift/current_database_schema.dart';
import 'package:pos_flutter/data/local/drift/customer_card_schema.dart';
import 'package:pos_flutter/domain/customer_cards/loyalty_program.dart';
import 'package:pos_flutter/domain/customer_cards/customer_card_snapshot.dart';
import 'package:pos_flutter/application/customer_cards/customer_card_renderer.dart';
import 'package:pos_flutter/domain/customer_cards/customer_card.dart';
import 'package:pos_flutter/domain/customer_cards/customer_card_code.dart';
import 'package:pos_flutter/data/local/drift/recognized_customer_card_sql.dart';
import 'package:pos_flutter/data/local/recovery/drift_recovery_snapshot_source.dart';
import 'package:pos_flutter/application/recovery/recovery_cancellation.dart';
import 'package:pos_flutter/application/recovery/recovery_customer_card_validator.dart';
import '../../support/variant_tracking_harness.dart';

extension _CloseHarness on VariantTrackingHarness {
  Future<void> dispose() async {
    await db.close();
    await config.dispose();
  }
}

class Capabilities extends SyncCapabilityStore {
  List<String>? value = ['customer_cards_v1', 'customer_card_short_codes_v1'];
  int reads = 0;
  @override
  Future<List<String>?> read(String endpoint) async {
    reads++;
    return value;
  }

  @override
  Future<void> write(String endpoint, List<String> capabilities) async {
    value = capabilities;
  }
}

CustomerCardCommandService service(
  VariantTrackingHarness h, {
  Capabilities? caps,
  String Function()? code,
}) => CustomerCardCommandService(
  store: h.cards,
  events: h.events,
  context: h.context,
  availability: SupplierReplenishmentAvailability(
    config: h.config,
    endpoint: SyncEndpointConfig(),
    store: caps ?? Capabilities(),
  ),
  history: h.history,
  newCode: code,
);
IssueCustomerCardsCommand issue({
  String? id,
  int count = 8,
  String paper = 'letter',
  String name = 'Comercio Ñandú',
}) => IssueCustomerCardsCommand(
  intentId: id ?? const Uuid().v4(),
  count: count,
  paper: paper,
  businessName: name,
);
LoyaltyProgram program([String name = 'Frecuentes']) => LoyaltyProgram(
  name: name,
  rateMicros: LoyaltyProgram.parseRate('0.125001'),
  targetPoints: 450,
  benefit: 'Beneficio capturado',
);

class BrokenRenderer implements CustomerCardRenderer {
  @override
  Future<Uint8List> render(
    CustomerCardSnapshot s,
    List<CustomerCard> c, {
    bool example = false,
  }) async => throw FileSystemException('fallo simulado');
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'emite TC + 12 dígitos y conserva contrato/PDF de tarjetas anteriores',
    () async {
      final h = VariantTrackingHarness();
      addTearDown(h.dispose);
      final batch = await service(h).issue(issue(count: 200));
      expect(
        batch.cards.every((c) => RegExp(r'^TC[0-9]{12}$').hasMatch(c.code)),
        isTrue,
      );
      expect(batch.cards.map((c) => c.code).toSet(), hasLength(200));
      const legacy = 'TC123456789012345678901234';
      final old = await service(h, code: () => legacy).issue(issue(count: 1));
      final event = (await h.storedEvents()).last;
      final restored = CustomerCardBatchIssuedPayload.fromJson(event.payload);
      expect(restored.cards.single.code, legacy);
      expect(CustomerCardCode.scan(legacy), legacy);
      expect(
        await CustomerCardPdf().render(old.snapshot, old.cards),
        isNotEmpty,
      );
      expect(
        CustomerCardPdf.modules(batch.cards.first.code),
        lessThan(CustomerCardPdf.modules(legacy)),
      );
    },
  );
  for (final short in [false, true]) {
    test(
      'push verifica capacidad corta sin perder pendientes: short=$short',
      () async {
        final h = VariantTrackingHarness(mode: AppMode.serverSync);
        addTearDown(h.dispose);
        final batch = await service(
          h,
          code: short ? null : () => 'TC123456789012345678901234',
        ).issue(issue(count: 1));
        final event = (await h.storedEvents()).single;
        var compatible = false, posts = 0;
        final client = MockClient((request) async {
          if (request.url.path == '/sync/health') {
            return http.Response(
              jsonEncode({
                'status': 'ok',
                'capabilities': [
                  'customer_cards_v1',
                  if (compatible) 'customer_card_short_codes_v1',
                ],
              }),
              200,
            );
          }
          posts++;
          expect(request.method, 'POST');
          return http.Response(
            jsonEncode({
              'results': [
                {
                  'event_id': event.eventId,
                  'status': 'accepted',
                  'server_sequence': 1,
                },
              ],
            }),
            200,
          );
        });
        addTearDown(client.close);
        final push = h.push('http://cards.test', client: client);
        if (short) {
          await expectLater(
            push.pushPendingEvents(),
            throwsA(isA<SyncPushException>()),
          );
          expect(posts, 0);
          expect(
            (await h.history.pendingEvents()).single.eventId,
            event.eventId,
          );
          expect(
            (await h.cards.batch(batch.id))!.cards.single.code,
            batch.cards.single.code,
          );
          compatible = true;
        }
        expect((await push.pushPendingEvents()).synced, 1);
        expect(posts, 1);
        expect(await h.history.pendingEvents(), isEmpty);
      },
    );
  }
  for (final mode in AppMode.values) {
    test(
      'v18→v19 conserva tarjetas, asignaciones y PDFs con rollback: ${mode.name}',
      () async {
        final dir = await Directory.systemTemp.createTemp(
          'short-cards-migration-',
        );
        addTearDown(() => dir.delete(recursive: true));
        final file = File('${dir.path}/database.sqlite');
        final h = VariantTrackingHarness(
          mode: mode,
          database: AppDatabase.forTesting(NativeDatabase(file)),
        );
        final batch = await service(
          h,
          code: () => 'TC123456789012345678901234',
        ).issue(issue(count: 1));
        await DriftCustomerCardDocuments(
          db: h.db,
          renderer: CustomerCardPdf(),
          context: h.context,
          directory: () async => dir,
        ).publish(batch, recovery: false);
        await h.dispose();
        var raw = sql.sqlite3.open(file.path);
        removeLinePricingForHistoricalFixture(raw);
        raw.execute('PRAGMA foreign_keys=OFF');
        final oldDdl = recognizedCustomerCardSql.singleWhere(
          (s) => s.startsWith('CREATE TABLE "customer_cards" '),
        );
        raw.execute(oldDdl.replaceFirst('"customer_cards"', '"old_cards"'));
        raw.execute('INSERT INTO old_cards SELECT * FROM customer_cards');
        raw.execute('DROP TABLE customer_cards');
        raw.execute('ALTER TABLE old_cards RENAME TO customer_cards');
        for (final trigger in customerCardExtraSql.where(
          (s) => s.contains(' ON customer_cards '),
        )) {
          raw.execute(trigger);
        }
        raw.execute(
          "INSERT INTO clientes(id,nombre) VALUES('customer','Conservar')",
        );
        raw.execute(
          'INSERT INTO customer_card_assignments(id,card_id,cliente_id) VALUES(?,?,?)',
          [batch.cards.single.id, batch.cards.single.id, 'customer'],
        );
        raw.execute('PRAGMA user_version=18');
        expect(hasRecognizedCustomerCardSchema(raw), isTrue);
        final before = {
          for (final row in raw.select(
            "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%' ORDER BY name",
          ))
            row['name']: raw
                .select('SELECT * FROM "${row['name']}"')
                .map((r) => Map<String, Object?>.from(r))
                .toList(),
        };
        raw.close();
        await expectLater(
          prepareAppDatabase(
            file,
            afterAlterForTesting: (_) => throw StateError('rollback'),
          ),
          throwsStateError,
        );
        raw = sql.sqlite3.open(file.path);
        expect(raw.select('PRAGMA user_version').single.values.single, 18);
        expect(hasRecognizedCustomerCardSchema(raw), isTrue);
        raw.close();
        await prepareAppDatabase(file);
        await prepareAppDatabase(file);
        raw = sql.sqlite3.open(file.path);
        try {
          expect(hasCurrentAppDatabaseSchema(raw), isTrue);
          expect(raw.select('PRAGMA foreign_key_check'), isEmpty);
          for (final entry in before.entries) {
            expect(
              raw
                  .select('SELECT * FROM "${entry.key}"')
                  .map((r) => Map<String, Object?>.from(r))
                  .toList(),
              entry.value,
              reason: entry.key,
            );
          }
        } finally {
          raw.close();
        }
        final reopened = VariantTrackingHarness(
          mode: mode,
          database: AppDatabase.forTesting(NativeDatabase(file)),
        );
        addTearDown(reopened.dispose);
        final next = await service(reopened).issue(issue(count: 1));
        expect(next.cards.single.code.length, 14);
        expect(
          (await reopened.loyalty.card(batch.cards.single.code))!.clienteId,
          'customer',
        );
      },
    );
  }
  for (final mode in AppMode.values) {
    test(
      '${mode.name}: programa exacto, versión, base y estado sin configurar',
      () async {
        final h = VariantTrackingHarness(mode: mode);
        addTearDown(h.dispose);
        final c = service(h);
        expect(await h.cards.program(), isNull);
        await c.saveProgram(
          SaveLoyaltyProgramCommand(program: program(), base: null),
        );
        final base = (await h.cards.program())!;
        expect(base.version, 1);
        expect(base.program!.rateMicros, 125001);
        expect(base.program!.rateText, '0.125001');
        await expectLater(
          c.saveProgram(
            SaveLoyaltyProgramCommand(program: program('Otro'), base: null),
          ),
          throwsStateError,
        );
        await c.saveProgram(
          SaveLoyaltyProgramCommand(program: null, base: base),
        );
        expect((await h.cards.program())!.version, 2);
        expect((await h.cards.program())!.program, isNull);
        expect(
          (await h.db.select(h.db.eventRefs).get()).length,
          mode == AppMode.standalone ? 0 : 2,
        );
      },
    );
    test(
      '${mode.name}: intención concurrente, replay y colisión atómicos sin efectos comerciales',
      () async {
        final h = VariantTrackingHarness(mode: mode);
        addTearDown(h.dispose);
        final caps = Capabilities();
        final c = service(h, caps: caps);
        final cmd = issue(count: 9);
        final results = await Future.wait([c.issue(cmd), c.issue(cmd)]);
        expect(
          results[0].cards.map((c) => c.code),
          results[1].cards.map((c) => c.code),
        );
        final e = (await h.storedEvents()).single;
        await CustomerCardEventHandler(h.cards).apply(e);
        expect((await h.db.select(h.db.customerCards).get()).length, 9);
        expect((await h.storedEvents()).length, 1);
        expect(
          e.deliveryStatus,
          mode == AppMode.standalone ? 'not_required' : 'pending',
        );
        expect(caps.reads, mode == AppMode.standalone ? 0 : 1);
        expect(
          (await h.db.select(h.db.eventRefs).get()).length,
          mode == AppMode.standalone ? 0 : 19,
        );
        for (final table in [
          'clientes',
          'sales',
          'cash_movements',
          'inventory_movements',
          'inventory_balances',
        ]) {
          expect(
            await h.db.customSelect('SELECT * FROM $table').get(),
            isEmpty,
          );
        }
        await expectLater(
          service(
            h,
            code: () => results.first.cards.first.code,
          ).issue(issue(count: 1)),
          throwsA(anything),
        );
        expect((await h.storedEvents()).length, 1);
        await expectLater(
          c.issue(issue(id: cmd.intentId, count: 8)),
          throwsStateError,
        );
      },
    );
  }
  test(
    'validación estricta: no hay defaults comerciales y no se persiste double',
    () {
      for (final value in ['', '0', '-1', '0.0000001', 'NaN', '1,2', '1e3']) {
        expect(() => LoyaltyProgram.parseRate(value), throwsFormatException);
      }
      expect(LoyaltyProgram.parseRate('1.000001'), 1000001);
      expect(
        () => LoyaltyProgram.fromJson({
          'name': 'n',
          'rate_micros': 1.2,
          'target_points': 1,
          'benefit': 'b',
        }),
        throwsFormatException,
      );
      expect(() => program(''), throwsFormatException);
      expect(
        () => CustomerCardSnapshot(businessName: ' ', paper: 'letter'),
        throwsFormatException,
      );
    },
  );
  test(
    'receptor incompatible bloquea antes de emitir, acreditación conserva offline',
    () async {
      final h = VariantTrackingHarness(mode: AppMode.serverSync);
      addTearDown(h.dispose);
      final caps = Capabilities()..value = [];
      final c = service(h, caps: caps);
      await expectLater(c.issue(issue()), throwsStateError);
      expect(await h.storedEvents(), isEmpty);
      await expectLater(
        c.saveProgram(
          SaveLoyaltyProgramCommand(program: program(), base: null),
        ),
        throwsStateError,
      );
      caps.value = ['customer_cards_v1'];
      await expectLater(c.issue(issue()), throwsStateError);
      expect(await h.storedEvents(), isEmpty);
      caps.value = ['customer_cards_v1', 'customer_card_short_codes_v1'];
      await c.issue(issue());
      expect((await h.storedEvents()).length, 1);
    },
  );
  test(
    'eco, replay, programa concurrente y códigos en conflicto convergen conservando evidencia',
    () async {
      final a = VariantTrackingHarness(mode: AppMode.serverSync),
          b = VariantTrackingHarness(mode: AppMode.serverSync);
      addTearDown(a.dispose);
      addTearDown(b.dispose);
      await service(
        a,
      ).saveProgram(SaveLoyaltyProgramCommand(program: program(), base: null));
      final root = (await a.storedEvents()).single.copyWith(
        serverSequence: 1,
        createdAtServer: DateTime.utc(2026, 12, 7),
        deliveryStatus: 'delivered',
      );
      await a.remote.applySyncedEvents([root]);
      await b.remote.applySyncedEvents([root]);
      await service(a).saveProgram(
        SaveLoyaltyProgramCommand(
          program: program('A'),
          base: await a.cards.program(),
        ),
      );
      await service(b).saveProgram(
        SaveLoyaltyProgramCommand(
          program: program('B'),
          base: await b.cards.program(),
        ),
      );
      await service(b).saveProgram(
        SaveLoyaltyProgramCommand(
          program: program('B2'),
          base: await b.cards.program(),
        ),
      );
      final winner = (await a.storedEvents()).last.copyWith(
        serverSequence: 2,
        createdAtServer: DateTime.utc(2026, 12, 7),
        deliveryStatus: 'delivered',
      );
      await a.remote.applySyncedEvents([winner, winner]);
      await b.remote.applySyncedEvents([winner, winner]);
      expect((await b.cards.program())!.program!.name, 'A');
      expect((await b.cards.program())!.version, 2);
      const code = 'TC123456789012345678901234';
      final batchA = await service(a, code: () => code).issue(issue(count: 1));
      final batchB = await service(b, code: () => code).issue(issue(count: 1));
      final official = (await a.storedEvents()).last.copyWith(
        serverSequence: 3,
        createdAtServer: DateTime.utc(2026, 12, 7),
        deliveryStatus: 'delivered',
      );
      await a.remote.applySyncedEvents([official, official]);
      await b.remote.applySyncedEvents([official, official]);
      expect(
        (await b.db.select(b.db.customerCards).get()).single.batchId,
        batchA.id,
      );
      expect((await b.cards.batch(batchB.id))!.deliveryStatus, 'conflict');
      await expectLater(
        service(b, code: () => code).issue(issue(count: 1)),
        throwsStateError,
      );
    },
  );
  test(
    'DB, fallo PDF, reinicio, caché perdida/corrupta y exportación explícita',
    () async {
      final dir = await Directory.systemTemp.createTemp('cards-crash-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/db');
      var h = VariantTrackingHarness(
        database: AppDatabase.forTesting(NativeDatabase(file)),
      );
      final cmd = issue();
      final batch = await service(h).issue(cmd);
      final broken = DriftCustomerCardDocuments(
        db: h.db,
        renderer: BrokenRenderer(),
        context: h.context,
        directory: () async => dir,
      );
      await expectLater(
        broken.publish(batch, recovery: false),
        throwsA(isA<FileSystemException>()),
      );
      final afterCache = DriftCustomerCardDocuments(
        db: h.db,
        renderer: CustomerCardPdf(),
        context: h.context,
        directory: () async => dir,
        afterCacheForTesting: () =>
            throw StateError('cierre entre archivo y DB'),
      );
      await expectLater(
        afterCache.publish(batch, recovery: false),
        throwsStateError,
      );
      expect(await h.db.select(h.db.customerCardDocuments).get(), isEmpty);
      expect((await h.db.select(h.db.customerCards).get()).length, 8);
      await h.dispose();
      await prepareAppDatabase(file);
      h = VariantTrackingHarness(
        database: AppDatabase.forTesting(NativeDatabase(file)),
      );
      addTearDown(h.dispose);
      final again = await service(h).issue(cmd);
      expect(again.cards.map((c) => c.code), batch.cards.map((c) => c.code));
      final docs = DriftCustomerCardDocuments(
        db: h.db,
        renderer: CustomerCardPdf(),
        context: h.context,
        directory: () async => dir,
      );
      final d = await docs.publish(again, recovery: false);
      expect((await docs.open(batch.id))!.bytes, d.bytes);
      expect(sha256.convert(d.bytes).toString(), d.hash);
      await File('${dir.path}/${d.exportId}.pdf').delete();
      await expectLater(docs.open(batch.id), throwsStateError);
      final recovered = await docs.publish(again, recovery: true);
      expect(recovered.bytes, d.bytes);
      expect(recovered.exportId, d.exportId);
      await File('${dir.path}/${d.exportId}.pdf').writeAsBytes([1, 2, 3]);
      await expectLater(docs.open(batch.id), throwsStateError);
      expect((await docs.publish(again, recovery: true)).hash, d.hash);
      await (h.db.update(h.db.customerCardDocuments)).write(
        CustomerCardDocumentsCompanion(bytes: Value(Uint8List.fromList([0]))),
      );
      final reexport = await docs.publish(again, recovery: true);
      expect(reexport.exportId, isNot(d.exportId));
      expect(reexport.isOriginal, isFalse);
      expect((await h.storedEvents()).length, 1);
      expect((await h.db.select(h.db.customerCards).get()).length, 8);
      final backup = File('${dir.path}/backup.sqlite');
      await h.db.customStatement('VACUUM INTO ?', [backup.path]);
      await prepareAppDatabase(backup);
      final restored = AppDatabase.forTesting(NativeDatabase(backup));
      addTearDown(restored.close);
      expect(
        (await restored.select(restored.customerCardDocuments).get()).length,
        2,
      );
      expect((await restored.select(restored.customerCards).get()).length, 8);
    },
  );
  test(
    'migración v16 completa, rollback, segunda apertura y conservación de todas las tablas',
    () async {
      final dir = await Directory.systemTemp.createTemp('cards-migration-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/db');
      final h = VariantTrackingHarness(
        database: AppDatabase.forTesting(NativeDatabase(file)),
      );
      await h.db.customSelect('SELECT 1').get();
      await h.dispose();
      var db = sql.sqlite3.open(file.path);
      removeLinePricingForHistoricalFixture(db);
      for (final t in [
        'loyalty_movements',
        'customer_card_assignments',
        ...customerCardTableNames.reversed,
      ]) {
        db.execute('DROP TABLE $t');
      }
      db.execute('PRAGMA user_version=16');
      db.execute("INSERT INTO clientes(id,nombre)VALUES('client','Conservar')");
      final before = {
        for (final row in db.select(
          "SELECT name FROM sqlite_master WHERE type='table' AND name NOT LIKE 'sqlite_%'",
        ))
          row['name']: db
              .select('SELECT * FROM "${row['name']}"')
              .map((r) => Map<String, Object?>.from(r))
              .toList(),
      };
      db.close();
      final original = await file.readAsBytes();
      await expectLater(
        prepareAppDatabase(
          file,
          afterAlterForTesting: (_) => throw StateError('interrupción'),
        ),
        throwsStateError,
      );
      db = sql.sqlite3.open(file.path);
      expect(db.select('PRAGMA user_version').single.values.single, 16);
      db.close();
      await prepareAppDatabase(file);
      await prepareAppDatabase(file);
      db = sql.sqlite3.open(file.path);
      expect(hasCurrentAppDatabaseSchema(db), isTrue);
      for (final e in before.entries) {
        expect(
          db
              .select('SELECT * FROM "${e.key}"')
              .map((r) => Map<String, Object?>.from(r))
              .toList(),
          e.value,
          reason: 'Conservar ${e.key}',
        );
      }
      db.close();
      expect(original, isNotEmpty);
    },
  );
  test(
    'recuperación lógica conserva datos, excluye PDFs y valida contra historia',
    () async {
      final h = VariantTrackingHarness(mode: AppMode.serverSync);
      addTearDown(h.dispose);
      final dir = await Directory.systemTemp.createTemp('cards-logical-');
      addTearDown(() => dir.delete(recursive: true));
      await service(
        h,
      ).saveProgram(SaveLoyaltyProgramCommand(program: program(), base: null));
      final batch = await service(h).issue(issue(count: 9));
      var seq = 0;
      for (final e in await h.storedEvents()) {
        await h.remote.applySyncedEvents([
          e.copyWith(
            serverSequence: ++seq,
            createdAtServer: DateTime.utc(2026, 12, 7),
            deliveryStatus: 'delivered',
          ),
        ]);
      }
      final snapshot = await DriftRecoverySnapshotSource(h.db).capture(
        privateDirectory: dir,
        mode: AppMode.serverSync,
        deviceId: h.context.deviceId,
        appRevision: 'test',
        cancellation: RecoveryCancellation(),
      );
      addTearDown(snapshot.close);
      RecoveryCustomerCardValidator.validate(snapshot);
      expect(snapshot.exportRows('customer_cards').length, 9);
      expect(
        snapshot.exportRows('customer_card_batches').single['id'],
        batch.id,
      );
      expect(snapshot.exportEntities, contains('loyalty_programs'));
      final entities = [
        'events',
        'event_refs',
        'units',
        'loyalty_programs',
        'customer_card_batches',
        'customer_cards',
      ];
      final chunks = <List<int>>[],
          descriptors = <Map<String, Object?>>[],
          summary = <String, Object?>{},
          digests = <String, String>{};
      for (final entity in entities) {
        final rows = snapshot.exportRows(entity).toList();
        final bytes = utf8.encode(
          rows
              .map(
                (r) => '${recoveryCanonical({'entity': entity, 'row': r})}\n',
              )
              .join(),
        );
        summary[entity] = '${rows.length}';
        digests[entity] = sha256
            .convert(
              utf8.encode(rows.map((r) => '${recoveryCanonical(r)}\n').join()),
            )
            .toString();
        if (rows.isNotEmpty) {
          descriptors.add({
            'index': chunks.length,
            'entity': entity,
            'rows': rows.length,
            'bytes': bytes.length,
            'sha256': sha256.convert(bytes).toString(),
          });
          chunks.add(bytes);
        }
      }
      summary['row_digests'] = digests;
      final descriptor = <String, Object?>{
        'format': 'pos-baseline-bootstrap/1',
        'bootstrap_version': 1,
        'dataset_id': const Uuid().v4(),
        'server_instance_id': const Uuid().v4(),
        'generation_id': const Uuid().v4(),
        'baseline_high_watermark': '2',
        'summary': summary,
        'chunks': descriptors,
      };
      final installed = await SqliteBaselineBootstrapInstaller(
        Directory('${dir.path}/new-tablet'),
      ).install(descriptor, (i) async => chunks[i]);
      await prepareAppDatabase(File(installed));
      final target = AppDatabase.forTesting(NativeDatabase(File(installed)));
      addTearDown(target.close);
      final targetStore = DriftCustomerCardStore(target);
      expect(
        (await targetStore.batch(batch.id))!.cards.map((c) => c.code),
        batch.cards.map((c) => c.code),
      );
      expect((await targetStore.program())!.program!.rateMicros, 125001);
      expect(await target.select(target.customerCardDocuments).get(), isEmpty);

      expect(
        snapshot.exportEntities,
        isNot(contains('customer_card_documents')),
      );
    },
  );
  test(
    'T01/T02 configuración anterior, guardado y nueva lectura conserva identidad y modo',
    () async {
      final dir = await Directory.systemTemp.createTemp('cards-config-');
      addTearDown(() => dir.delete(recursive: true));
      final store = AppConfigFileStore(directoryProvider: () async => dir);
      await File('${dir.path}/app_config.json').writeAsString(
        jsonEncode({
          'mode': 'server_sync',
          'setup_completed': true,
          'business_name': 'Anterior',
          'user_id': 'usuario-anterior',
          'user_name': 'Nombre',
          'sync_provider': 'pos_server',
        }),
      );
      final old = await store.readConfig();
      await store.saveConfig(old.copyWith(businessName: 'Comercio Café Ñandú'));
      final current = await AppConfigFileStore(
        directoryProvider: () async => dir,
      ).readConfig();
      expect(current.businessName, 'Comercio Café Ñandú');
      expect(current.mode, old.mode);
      expect(current.userId, old.userId);
      expect(current.userName, old.userName);
      expect(current.setupCompleted, old.setupCompleted);
      expect(current.syncProvider, old.syncProvider);
      await store.saveConfig(current.copyWith(businessName: 'Miradent'));
      expect((await store.readConfig()).businessName, 'Miradent');
    },
  );
  for (final mode in AppMode.values) {
    test(
      'T16 restore real con PDF original, programa, tarjetas y refs: ${mode.name}',
      () async {
        final dir = await Directory.systemTemp.createTemp('cards-restore-');
        addTearDown(() => dir.delete(recursive: true));
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(
              const MethodChannel('plugins.flutter.io/path_provider'),
              (_) async => dir.path,
            );
        addTearDown(
          () => TestDefaultBinaryMessengerBinding
              .instance
              .defaultBinaryMessenger
              .setMockMethodCallHandler(
                const MethodChannel('plugins.flutter.io/path_provider'),
                null,
              ),
        );
        final h = VariantTrackingHarness(mode: mode);
        addTearDown(h.config.dispose);
        await service(h).saveProgram(
          SaveLoyaltyProgramCommand(program: program(), base: null),
        );
        final batch = await service(h).issue(issue());
        final reader = DriftDatabaseStateReader(db: h.db),
            before = await DriftDatabaseStateReader(db: h.db).readState();
        final docs = DriftCustomerCardDocuments(
          db: h.db,
          renderer: CustomerCardPdf(),
          context: h.context,
          directory: () async => dir,
        );
        final original = await docs.publish(batch, recovery: false);
        final after = await reader.readState();
        expect(after.lastLocalSequence, before.lastLocalSequence);
        expect(after.dataRevision, greaterThan(before.dataRevision!));
        final snapshot = await DriftDatabaseSnapshotService(
          db: h.db,
          stateReader: reader,
        ).createSnapshot();
        expect(snapshot.dataRevision, after.dataRevision);
        await DriftDatabaseRestoreService(
          db: h.db,
        ).restoreSnapshot(snapshot.file, sha256: snapshot.sha256);
        final restored = AppDatabase();
        addTearDown(restored.close);
        final store = DriftCustomerCardStore(restored);
        expect(
          (await store.batch(batch.id))!.cards.map((c) => c.code),
          batch.cards.map((c) => c.code),
        );
        expect((await store.program())!.program!.rateMicros, 125001);
        expect(
          (await restored.select(restored.eventRefs).get()).length,
          mode == AppMode.standalone ? 0 : 18,
        );
        final recoveredDocs = DriftCustomerCardDocuments(
          db: restored,
          renderer: BrokenRenderer(),
          context: h.context,
          directory: () async => dir,
        );
        expect((await recoveredDocs.open(batch.id))!.bytes, original.bytes);
        await File('${dir.path}/${original.exportId}.pdf').delete();
        expect(
          (await recoveredDocs.publish(
            (await store.batch(batch.id))!,
            recovery: true,
          )).bytes,
          original.bytes,
        );
        await snapshot.file.parent.delete(recursive: true);
      },
    );
  }
  test(
    'PDF Carta/A4 1,8,9,200: rendimiento y fixtures de identificación persistida',
    () async {
      final output = Directory(
        Platform.environment['CUSTOMER_CARDS_PDF_OUTPUT'] ??
            '${Directory.systemTemp.path}/customer-card-pdfs',
      );
      await output.create(recursive: true);
      for (final paper in ['letter', 'a4']) {
        for (final n in [1, 8, 9, 200]) {
          final h = VariantTrackingHarness();
          try {
            final issuance = Stopwatch()..start();
            final batch = await service(h).issue(
              issue(
                count: n,
                paper: paper,
                name:
                    'Abarrotes Ñandú · Café, lácteos y artículos de alimentación para toda la familia',
              ),
            );
            issuance.stop();
            final sw = Stopwatch()..start();
            final bytes = await CustomerCardPdf().render(
              batch.snapshot,
              batch.cards,
            );
            sw.stop();
            expect(sw.elapsedMilliseconds, lessThan(30000));
            for (final c in batch.cards) {
              expect(
                CustomerCardPdf.moduleWidth(c.code),
                greaterThanOrEqualTo(.254 * 72 / 25.4),
              );
            }
            await File('${output.path}/$paper-$n.pdf').writeAsBytes(bytes);
            await File('${output.path}/$paper-$n.json').writeAsString(
              jsonEncode({
                'batch': batch.id,
                'codes': batch.cards.map((c) => c.code).toList(),
                'ms': sw.elapsedMilliseconds,
                'issuance_ms': issuance.elapsedMilliseconds,
                'total_ms':
                    issuance.elapsedMilliseconds + sw.elapsedMilliseconds,
                'bytes': bytes.length,
              }),
            );
          } finally {
            await h.dispose();
          }
        }
      }
    },
  );
  test(
    'cambiar comercio/programa solo afecta lotes nuevos; PDF previo conserva bytes',
    () async {
      final h = VariantTrackingHarness();
      addTearDown(h.dispose);
      final dir = await Directory.systemTemp.createTemp('cards-frozen-');
      addTearDown(() => dir.delete(recursive: true));
      final b = await service(h).issue(issue(name: 'Comercio anterior'));
      final docs = DriftCustomerCardDocuments(
        db: h.db,
        renderer: CustomerCardPdf(),
        context: h.context,
        directory: () async => dir,
      );
      final original = await docs.publish(b, recovery: false);
      h.config.update(h.config.config.copyWith(businessName: 'Comercio nuevo'));
      await service(h).saveProgram(
        SaveLoyaltyProgramCommand(
          program: program('Programa nuevo'),
          base: null,
        ),
      );
      final next = await service(
        h,
      ).issue(issue(count: 1, name: h.config.config.businessName));
      expect(next.snapshot.businessName, 'Comercio nuevo');
      expect(
        (await h.cards.batch(b.id))!.snapshot.businessName,
        'Comercio anterior',
      );
      expect((await docs.open(b.id))!.bytes, original.bytes);
      expect((await docs.open(b.id))!.exportId, original.exportId);
    },
  );
  test('nombre comercial máximo sin truncado; ejemplo no emite', () async {
    final h = VariantTrackingHarness();
    addTearDown(h.dispose);
    final b = await service(
      h,
    ).issue(issue(count: 1, name: List.filled(160, 'W').join()));
    final bytes = await CustomerCardPdf().render(b.snapshot, b.cards);
    final dir = Directory(
      Platform.environment['CUSTOMER_CARDS_PDF_OUTPUT'] ??
          '${Directory.systemTemp.path}/customer-card-pdfs',
    );
    await dir.create(recursive: true);
    await File('${dir.path}/long-160.pdf').writeAsBytes(bytes);
    await File('${dir.path}/long-160.json').writeAsString(
      jsonEncode({
        'codes': b.cards.map((c) => c.code).toList(),
        'ms': 0,
        'bytes': bytes.length,
      }),
    );
    final prior = (await h.storedEvents()).length;
    final example = await CustomerCardPdf().render(
      CustomerCardSnapshot(
        businessName: 'Comercio de ejemplo',
        paper: 'letter',
      ),
      const [
        CustomerCard(
          id: 'example',
          code: 'TC000000000000000000000000',
          position: 0,
        ),
      ],
      example: true,
    );
    await File('${dir.path}/example.pdf').writeAsBytes(example);
    await File('${dir.path}/example.json').writeAsString(
      jsonEncode({
        'codes': ['TC000000000000000000000000'],
        'ms': 0,
        'bytes': example.length,
      }),
    );
    expect((await h.storedEvents()).length, prior);
  });
}
