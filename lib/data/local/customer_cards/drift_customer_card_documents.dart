import 'dart:io';
import 'package:crypto/crypto.dart';
import 'package:drift/drift.dart';
import 'package:path_provider/path_provider.dart';
import 'package:uuid/uuid.dart';
import '../../../application/commands/local_command_context.dart';
import '../../../application/customer_cards/customer_card_document.dart';
import '../../../application/customer_cards/customer_card_documents.dart';
import '../../../application/customer_cards/customer_card_renderer.dart';
import '../../../domain/customer_cards/customer_card_batch.dart';
import '../drift/app_database.dart';

/// SQLite conserva el original durable; el archivo es una caché verificable.
class DriftCustomerCardDocuments implements CustomerCardDocuments {
  DriftCustomerCardDocuments({
    required this.db,
    required this.renderer,
    required this.context,
    Future<Directory> Function()? directory,
    this.afterCacheForTesting,
  }) : directory = directory ?? _defaultDirectory;
  final void Function()? afterCacheForTesting;
  final AppDatabase db;
  final CustomerCardRenderer renderer;
  final LocalCommandContext context;
  final Future<Directory> Function() directory;
  static Future<Directory> _defaultDirectory() async => Directory(
    '${(await getApplicationSupportDirectory()).path}/customer_cards',
  ).create(recursive: true);
  final Map<String, Future<CustomerCardDocument>> _publishing = {};
  static bool _validExportId(String id) => RegExp(
    r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
  ).hasMatch(id);
  Future<void>? _initialization;
  Future<void> _initialize() => _initialization ??= _cleanOrphans();
  Future<void> _cleanOrphans() async {
    final dir = await directory();
    await dir.create(recursive: true);
    final rows = await db
        .customSelect('SELECT export_id FROM customer_card_documents')
        .get();
    final durable = rows.map((r) => r.read<String>('export_id')).toSet();
    await for (final entry in dir.list()) {
      if (entry is! File) continue;
      final name = entry.uri.pathSegments.last;
      final match = RegExp(r'^([0-9a-f-]{36})\.(pdf|tmp)$').firstMatch(name);
      if (match != null && (match[2] == 'tmp' || !durable.contains(match[1]))) {
        await entry.delete();
      }
    }
  }

  @override
  Future<CustomerCardDocument?> open(String batchId) async {
    await _initialize();
    final batch = await (db.select(
      db.customerCardBatches,
    )..where((t) => t.id.equals(batchId))).getSingleOrNull();
    if (batch == null) {
      throw StateError(
        'La emisión no tiene una proyección vigente. Revisa su conflicto antes de imprimir.',
      );
    }
    final event = await (db.select(
      db.events,
    )..where((t) => t.eventId.equals(batch.createdEventId!))).getSingleOrNull();
    if (event == null ||
        ['conflict', 'rejected'].contains(event.deliveryStatus)) {
      throw StateError('Emisión rechazada; no imprimas sus códigos.');
    }
    final rows =
        await (db.select(db.customerCardDocuments)
              ..where(
                (t) =>
                    t.batchId.equals(batchId) &
                    t.eventId.equals(batch.createdEventId!),
              )
              ..orderBy([
                (t) => OrderingTerm.desc(t.createdAtMs),
                (t) => OrderingTerm.desc(t.exportId),
              ]))
            .get();
    if (rows.isEmpty) return null;
    final row = rows.first;
    if (!_validExportId(row.exportId)) {
      throw StateError(
        'Referencia de PDF inválida. Usa recuperación explícita.',
      );
    }
    final file = File('${(await directory()).path}/${row.exportId}.pdf');
    if (sha256.convert(row.bytes).toString() != row.sha256 ||
        !await file.exists() ||
        sha256.convert(await file.readAsBytes()).toString() != row.sha256) {
      throw StateError(
        'PDF ausente o corrupto. Usa recuperación explícita; se conservarán los mismos códigos.',
      );
    }
    return CustomerCardDocument(
      exportId: row.exportId,
      batchId: batchId,
      bytes: row.bytes,
      hash: row.sha256,
      isOriginal: row.isOriginal,
    );
  }

  @override
  Future<CustomerCardDocument> publish(
    CustomerCardBatch batch, {
    required bool recovery,
  }) {
    final pending = _publishing[batch.id];
    if (pending != null) return pending;
    final result = _publish(batch, recovery: recovery);
    _publishing[batch.id] = result;
    return result.whenComplete(() => _publishing.remove(batch.id));
  }

  Future<CustomerCardDocument> _publish(
    CustomerCardBatch batch, {
    required bool recovery,
  }) async {
    await _initialize();
    if (['conflict', 'rejected'].contains(batch.deliveryStatus)) {
      throw StateError(
        'La emisión fue rechazada. Sus códigos quedan reservados; no imprimas este lote.',
      );
    }
    final rows =
        await (db.select(db.customerCardDocuments)
              ..where(
                (t) =>
                    t.batchId.equals(batch.id) &
                    t.eventId.equals(batch.eventId),
              )
              ..orderBy([(t) => OrderingTerm.desc(t.createdAtMs)]))
            .get();
    if (rows.isNotEmpty) {
      if (!recovery) return (await open(batch.id))!;
      final prior = rows.first;
      if (_validExportId(prior.exportId) &&
          sha256.convert(prior.bytes).toString() == prior.sha256) {
        await _cache(prior.exportId, prior.bytes);
        return (await open(batch.id))!;
      }
    }
    final bytes = await renderer.render(batch.snapshot, batch.cards);
    final id = const Uuid().v4(), hash = sha256.convert(bytes).toString();
    await _cache(
      id,
      bytes,
    ); // Crash here: harmless cache orphan; emission remains committed.
    afterCacheForTesting?.call();
    final original =
        rows.isEmpty && !recovery && batch.deviceId == context.deviceId;
    await db
        .into(db.customerCardDocuments)
        .insert(
          CustomerCardDocumentsCompanion.insert(
            exportId: id,
            batchId: batch.id,
            eventId: batch.eventId,
            bytes: bytes,
            sha256: hash,
            createdAtMs:
                rows.isNotEmpty &&
                    DateTime.now().millisecondsSinceEpoch <=
                        rows.first.createdAtMs
                ? rows.first.createdAtMs + 1
                : DateTime.now().millisecondsSinceEpoch,
            isOriginal: original,
          ),
        );
    return (await open(batch.id))!;
  }

  Future<void> _cache(String id, List<int> bytes) async {
    if (!_validExportId(id)) throw StateError('Referencia de PDF inválida.');
    final dir = await directory();
    await dir.create(recursive: true);
    final tmp = File('${dir.path}/$id.tmp'),
        target = File('${dir.path}/$id.pdf');
    await tmp.writeAsBytes(bytes, flush: true);
    await tmp.rename(target.path);
  }
}
