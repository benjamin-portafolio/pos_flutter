import 'dart:convert';

import 'package:pos_flutter/application/commands/creditos/credito_command_service.dart';
import 'package:pos_flutter/application/commands/creditos/registrar_abono_command.dart';
import 'package:pos_flutter/application/commands/ventas/agregar_producto_borrador_command.dart';
import 'package:pos_flutter/application/commands/ventas/confirmar_venta_command.dart';
import 'package:pos_flutter/application/commands/ventas/prepare_sale_adjustment.dart';
import 'package:pos_flutter/application/commands/ventas/registrar_devolucion_venta_command.dart';
import 'package:pos_flutter/application/commands/ventas/venta_command_service.dart';
import 'package:pos_flutter/application/sync/payloads/devolucion_venta_registrada_payload.dart';
import 'package:pos_flutter/application/sync/payloads/loyalty_points_redeemed_payload.dart';
import 'package:pos_flutter/application/sync/payloads/venta_confirmada_payload.dart';
import 'package:pos_flutter/data/local/drift/app_database.dart';
import 'package:pos_flutter/data/local/drift/drift_cash_projection_store.dart';
import 'package:pos_flutter/data/local/drift/drift_customer_credit_store.dart';
import 'package:uuid/uuid.dart';

import 'loyalty_redemption_harness.dart';

/// Proyecciones SQLite reales. Un grupo acreditado por comandos se replica con
/// nuevas identidades UUID, conservando contratos, dependencias, refs y FK.
/// Nunca lee archivos SQLite externos. Preparación excluida de las mediciones.
class LoyaltyOverviewVolumeFixture {
  LoyaltyOverviewVolumeFixture(this.h);
  final LoyaltyRedemptionHarness h;
  AppDatabase get db => h.db;
  static final now = DateTime(2026, 12, 19, 18);
  final counts = <String, int>{};
  final customerIds = <String>[];
  int preparationMicros = 0;

  Future<void> build({int customers = 5000}) async {
    final watch = Stopwatch()..start();
    await h.prepare();
    // ignore: avoid_print
    print('S4 fixture: catálogo y programa preparados');
    final zeroVariant = (await h.create(
      tracked: false,
      standardCost: '10',
    )).variantId;
    final staticEvents = (await db.select(db.events).get())
        .where((e) => e.aggregateId != h.customerId)
        .map((e) => e.eventId)
        .toSet();
    final saleDates = <String, DateTime>{};
    Future<void> sale(
      int index, {
      bool credit = false,
      bool zero = false,
      int quantity = 1,
      bool refund = false,
    }) async {
      for (var i = 0; i < quantity; i++) {
        await h.drafts.agregar(
          AgregarProductoBorradorCommand(
            variantId: zero ? zeroVariant : h.variantId,
          ),
        );
      }
      final draft = (await db.saleDao.findDraft(
        h.context.userId,
        h.context.deviceId,
      ))!;
      await VentaCommandService(
        drafts: db.saleDao,
        products: h.products,
        inventory: h.inventory,
        events: h.events,
        context: h.context,
        clientes: h.clientes,
        loyalty: h.loyaltyCommands,
      ).confirmar(
        ConfirmarVentaCommand(
          saleId: draft.id,
          expectedDraftEventId: draft.lastEventId!,
          expectedTotalMinor: draft.totalMinor,
          clienteId: h.customerId,
          paymentMethod: credit ? 'credit' : 'cash',
        ),
      );
      saleDates[draft.id] = now.subtract(Duration(days: (9 - index) * 7));
      if (refund) {
        h.config.update(h.config.config.copyWith(cashEnabled: false));
        final intent =
            await PrepareSaleAdjustment(
              h.adjustments,
              DriftCashProjectionStore(db),
            ).call(
              saleId: draft.id,
              expectedRevision: 0,
              voidSale: false,
              reason: 'Fixture S4',
              action: 'refund_completed',
              selections: {
                (await db.saleDao.items(draft.id)).first.id: (
                  quantity: 1,
                  destination: 'untracked',
                ),
              },
            );
        await h.adjustments.devolver(
          RegistrarDevolucionVentaCommand(
            payload: DevolucionVentaRegistradaPayload.fromJson(intent.toJson()),
            userId: h.context.userId,
            deviceId: h.context.deviceId,
          ),
        );
      }
    }

    final credit = CreditoCommandService(
      store: DriftCustomerCreditStore(db),
      clientes: h.clientes,
      events: h.events,
      context: h.context,
    );
    Future<void> pay(int amount) => credit.registrarAbono(
      RegistrarAbonoCommand(
        id: const Uuid().v4(),
        clienteId: h.customerId,
        amountMinor: amount,
        method: 'transfer',
      ),
    );
    await sale(0);
    await sale(1, zero: true);
    await sale(2, credit: true);
    await pay(1000); // Liquidado.
    await sale(3, credit: true);
    await pay(300); // Abono parcial; puntos aún pendientes.
    await sale(4, credit: true); // Sin abonos.
    await sale(5, quantity: 2, refund: true); // Devolución parcial.
    await sale(
      6,
      refund: true,
    ); // Devolución total; generación bruta conservada.
    await sale(7);
    await sale(8);
    await sale(9);
    await h.loyaltyCommands.redeem(await h.intent());
    // ignore: avoid_print
    print('S4 fixture: grupo comercial validado por comandos');

    // Todos los eventos de catálogo/programa son compartidos e inmutables.
    final allEvents = await db.select(db.events).get();
    staticEvents.addAll(
      allEvents
          .where(
            (e) =>
                e.eventType == 'producto_creado' ||
                e.eventType == 'loyalty_program_saved',
          )
          .map((e) => e.eventId),
    );
    final dynamicEvents = allEvents
        .where((e) => !staticEvents.contains(e.eventId))
        .toList();
    final dynamicIds = dynamicEvents.map((e) => e.eventId).toSet();
    final tables = <String, List<Map<String, Object?>>>{};
    for (final table in [
      'events',
      'clientes',
      'sales',
      'sale_items',
      'sale_payments',
      'credit_sales',
      'customer_payments',
      'credit_allocations',
      'sale_adjustments',
      'sale_adjustment_lines',
      'sale_credit_reductions',
      'sale_adjustment_intents',
      'loyalty_movements',
      'event_refs',
    ]) {
      var rows = (await db.customSelect('SELECT * FROM "$table"').get())
          .map((r) => Map<String, Object?>.from(r.data))
          .toList();
      if (table == 'events' || table == 'event_refs') {
        rows = rows.where((r) => dynamicIds.contains(r['event_id'])).toList();
      }
      tables[table] = rows;
    }
    // Desplaza las confirmaciones por semana. Las compensaciones y los abonos
    // conservan fecha posterior; fechas de payload y proyección son coherentes.
    for (final entry in tables.entries) {
      for (final row in entry.value) {
        final at = entry.key == 'events'
            ? saleDates[row['aggregate_id']] ?? now
            : entry.key == 'sales'
            ? saleDates[row['id']]
            : null;
        if (at != null) {
          if (row.containsKey('created_at_local')) {
            row['created_at_local'] = at.millisecondsSinceEpoch ~/ 1000;
          }
          if (row.containsKey('updated_at_local')) {
            row['updated_at_local'] = at.millisecondsSinceEpoch ~/ 1000;
          }
        }
        if (entry.key == 'loyalty_movements' && row['kind'] == 'earn') {
          row['occurred_at_ms'] =
              saleDates[row['sale_id']]!.millisecondsSinceEpoch;
        }
        for (final col in ['payload', 'payload_json']) {
          if (row[col] is String) {
            final json = Map<String, Object?>.from(
              jsonDecode(row[col] as String) as Map,
            );
            if (json.containsKey('occurred_at_ms')) {
              json['occurred_at_ms'] = (at ?? now).millisecondsSinceEpoch;
            }
            if (json.containsKey('business_date')) {
              json['business_date'] = '2026-12-19';
            }
            row[col] = jsonEncode(json);
          }
        }
        if (row.containsKey('occurred_at_ms') &&
            entry.key != 'loyalty_movements') {
          row['occurred_at_ms'] = now.millisecondsSinceEpoch;
        }
        if (row.containsKey('business_date')) {
          row['business_date'] = '2026-12-19';
        }
      }
    }
    // Una fecha anterior al primer evento comercial para la identidad.
    for (final row in tables['events']!) {
      if (row['event_type'] == 'cliente_creado') {
        row['created_at_local'] =
            now.subtract(const Duration(days: 100)).millisecondsSinceEpoch ~/
            1000;
      }
    }
    final normalizedEvents = {
      for (final row in tables['events']!) row['event_id']: row,
    };
    for (final row in tables['sale_adjustment_intents']!) {
      final event = normalizedEvents[row['event_id']]!;
      final envelope = Map<String, Object?>.from(
        jsonDecode(row['event_json'] as String) as Map,
      );
      envelope['created_at_local'] = DateTime.fromMillisecondsSinceEpoch(
        (event['created_at_local'] as int) * 1000,
      ).toUtc().toIso8601String();
      envelope['payload'] = jsonDecode(event['payload'] as String);
      row['event_json'] = jsonEncode(envelope);
    }
    // Todas las identidades propias, incluidas refs y partidas, se remapean.
    final identities = <String>{h.customerId};
    for (final entry in tables.entries) {
      for (final row in entry.value) {
        for (final key in ['id', 'event_id', 'event_ref_id', 'operation_id']) {
          if (row[key] case final String id) identities.add(id);
        }
      }
    }
    final sortedIds = identities.toList()..sort();
    Object? replace(Object? value, Map<String, String> ids, int offset) {
      if (value is String) {
        if (ids.containsKey(value)) return ids[value];
        if (value.startsWith('{') || value.startsWith('[')) {
          return jsonEncode(replace(jsonDecode(value), ids, offset));
        }
        return value;
      }
      if (value is List) {
        return value.map((v) => replace(v, ids, offset)).toList();
      }
      if (value is Map) {
        return value.map(
          (k, v) => MapEntry(
            k,
            k == 'occurred_at_ms' && v is int
                ? v - Duration(days: offset).inMilliseconds
                : k == 'business_date' && v is String
                ? DateTime.parse(v)
                      .subtract(Duration(days: offset))
                      .toIso8601String()
                      .substring(0, 10)
                : k == 'created_at_local' && v is String
                ? DateTime.parse(
                    v,
                  ).subtract(Duration(days: offset)).toIso8601String()
                : replace(v, ids, offset),
          ),
        );
      }
      return value;
    }

    // Reescribe también el primer grupo para que todas las fechas sean las
    // mismas en cada repetición. Las tablas estáticas permanecen compartidas.
    await db.transaction(() async {
      await db.customStatement('PRAGMA defer_foreign_keys=ON');
      for (final table in tables.keys.toList().reversed) {
        if (table == 'events') {
          for (final id in dynamicIds) {
            await db.customStatement('DELETE FROM events WHERE event_id=?', [
              id,
            ]);
          }
        } else if (table == 'event_refs') {
          for (final id in dynamicIds) {
            await db.customStatement(
              'DELETE FROM event_refs WHERE event_id=?',
              [id],
            );
          }
        } else {
          await db.customStatement('DELETE FROM "$table"');
        }
      }
      for (var base = 0; base < customers; base += 50) {
        await db.batch((batch) {
          for (
            var customer = base;
            customer < customers && customer < base + 50;
            customer++
          ) {
            final ids = <String, String>{
              for (var j = 0; j < sortedIds.length; j++)
                sortedIds[j]:
                    '44000000-0000-4000-8000-${(customer * 10000 + j + 1).toRadixString(16).padLeft(12, '0')}',
            };
            customerIds.add(ids[h.customerId]!);
            final offset = customer % 4;
            final name = 'Cliente ${customer.toString().padLeft(5, '0')}';
            final phone = '+52 (55) ${customer.toString().padLeft(8, '0')}';
            for (final entry in tables.entries) {
              for (final original in entry.value) {
                final row = <String, Object?>{
                  for (final col in original.entries)
                    if (!(entry.key == 'events' && col.key == 'local_sequence'))
                      col.key: replace(col.value, ids, offset),
                };
                for (final col in ['created_at_local', 'updated_at_local']) {
                  if (row[col] is int) {
                    row[col] =
                        (row[col] as int) - Duration(days: offset).inSeconds;
                  }
                }
                if (row['occurred_at_ms'] is int) {
                  row['occurred_at_ms'] =
                      (row['occurred_at_ms'] as int) -
                      Duration(days: offset).inMilliseconds;
                }
                if (row['business_date'] is String) {
                  row['business_date'] =
                      DateTime.parse(row['business_date'] as String)
                          .subtract(Duration(days: offset))
                          .toIso8601String()
                          .substring(0, 10);
                }
                if (entry.key == 'clientes') {
                  row['nombre'] = name;
                  row['telefono'] = phone;
                }
                if (entry.key == 'events') {
                  final json = Map<String, Object?>.from(
                    jsonDecode(row['payload'] as String) as Map,
                  );
                  if (json.containsKey('cliente_nombre')) {
                    json['cliente_nombre'] = name;
                  }
                  if (row['event_type'] == 'cliente_creado') {
                    json['nombre'] = name;
                    json['telefono'] = phone;
                  }
                  row['payload'] = jsonEncode(json);
                  // Validación de los contratos usados por la consulta, por fila.
                  if (row['event_type'] == VentaConfirmadaPayload.eventType) {
                    VentaConfirmadaPayload.fromJson(json);
                  }
                  if (row['event_type'] ==
                      DevolucionVentaRegistradaPayload.eventType) {
                    DevolucionVentaRegistradaPayload.fromJson(json);
                  }
                  if (row['event_type'] ==
                      LoyaltyPointsRedeemedPayload.eventType) {
                    LoyaltyPointsRedeemedPayload.fromJson(json);
                  }
                }
                final columns = row.keys.map((k) => '"$k"').join(',');
                batch.customStatement(
                  'INSERT INTO "${entry.key}" ($columns) VALUES (${List.filled(row.length, '?').join(',')})',
                  row.values.toList(),
                );
              }
            }
          }
        });
      }
    });
    for (final table in db.allTables) {
      counts[table.actualTableName] =
          (await db
                  .customSelect(
                    'SELECT COUNT(*) AS n FROM "${table.actualTableName}"',
                  )
                  .getSingle())
              .read<int>('n');
    }
    // ignore: avoid_print
    print(
      'S4 fixture: $customers clientes, ${counts['sales']} ventas insertadas',
    );
    final fk = await db.customSelect('PRAGMA foreign_key_check').get();
    if (fk.isNotEmpty) throw StateError('Fixture FK: ${fk.map((r) => r.data)}');
    preparationMicros = watch.elapsedMicroseconds;
  }
}
