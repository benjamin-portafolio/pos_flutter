import 'dart:convert';
import 'dart:math';
import 'package:drift/drift.dart';
import 'package:uuid/uuid.dart';
import '../../../application/barcodes/barcode_allocation_store.dart';
import '../../../domain/articulos/barcode_source.dart';
import '../drift/app_database.dart';
import 'barcode_consumption_fence.dart';

class DriftBarcodeAllocationStore implements BarcodeAllocationStore {
  DriftBarcodeAllocationStore({
    required this.db,
    required this.installationId,
    required this.fence,
  });
  final AppDatabase db;
  final String installationId;
  final BarcodeConsumptionFence fence;
  Future<T> _locked<T>(
    Future<T> Function(Map<String, Object?>, Future<void> Function()) action,
  ) => fence.locked((s, save) => db.transaction(() => action(s, save)));
  Future<void> _issue(String code, {String? block}) async {
    await db.customStatement(
      'INSERT INTO barcode_local_issues(barcode,installation_id,block_id) VALUES(?,?,?)',
      [code, installationId, block],
    );
  }

  @override
  Future<String> consumeStandalone() => _locked((s, save) async {
    final epoch = s['epoch'] as String;
    final key = 'standalone:$installationId:$epoch';
    final water = Map<String, Object?>.from(s['watermarks'] as Map);
    final rows = await db
        .customSelect(
          'SELECT * FROM barcode_local_allocator WHERE installation_id=?',
          variables: [Variable(key)],
        )
        .get();
    if (rows.isEmpty) {
      // 12 random decimal namespace digits. Only SQLite increments the counter.
      final random = Random.secure();
      final namespace = List.generate(12, (_) => random.nextInt(10)).join();
      await db.customStatement(
        'INSERT INTO barcode_local_allocator VALUES(?,?,1)',
        [key, namespace],
      );
    }
    final row =
        (await db
                .customSelect(
                  'SELECT * FROM barcode_local_allocator WHERE installation_id=?',
                  variables: [Variable(key)],
                )
                .getSingle())
            .data;
    var next = max(row['next_value'] as int, water[key] as int? ?? 1);
    while (next <= barcodeLimit) {
      final code = '2901${row['namespace']}${next.toString().padLeft(16, '0')}';
      next++;
      if ((await db
              .customSelect(
                'SELECT 1 FROM barcode_local_claims WHERE barcode=? UNION SELECT 1 FROM barcode_local_issues WHERE barcode=?',
                variables: [Variable(code), Variable(code)],
              )
              .get())
          .isNotEmpty) {
        continue;
      }
      water[key] = next;
      s['watermarks'] = water;
      await save();
      await db.customStatement(
        'UPDATE barcode_local_allocator SET next_value=? WHERE installation_id=?',
        [next, key],
      );
      await _issue(code);
      return code;
    }
    throw StateError('Espacio de códigos agotado.');
  });
  @override
  Future<String> consumeOffline() => _locked((s, save) async {
    final water = Map<String, Object?>.from(s['watermarks'] as Map);
    final blocks = await db
        .customSelect(
          'SELECT * FROM barcode_local_blocks WHERE installation_id=? AND next_value<=range_end ORDER BY range_start',
          variables: [Variable(installationId)],
        )
        .get();
    for (final r in blocks) {
      final b = r.data;
      final id = b['block_id'] as String;
      // Absence means a cloned/restored foreign DB, not an unspent block.
      if (!water.containsKey(id)) continue;
      var next = max<int>(b['next_value'] as int, water[id] as int);
      while (next <= (b['range_end'] as int)) {
        final code = serverBarcode(next++);
        final exists = await db
            .customSelect(
              'SELECT 1 FROM barcode_local_claims WHERE barcode=? UNION SELECT 1 FROM barcode_local_issues WHERE barcode=?',
              variables: [Variable(code), Variable(code)],
            )
            .get();
        water[id] = next;
        s['watermarks'] = water;
        await save();
        await db.customStatement(
          'UPDATE barcode_local_blocks SET next_value=? WHERE block_id=?',
          [next, id],
        );
        if (exists.isNotEmpty) continue;
        await _issue(code, block: id);
        return code;
      }
    }
    throw StateError(
      'No hay códigos offline disponibles. Conecta para reservar otro bloque.',
    );
  });
  @override
  Future<int> remaining() => fence.locked((s, _) async {
    final water = s['watermarks'] as Map;
    final rows = await db
        .customSelect(
          'SELECT * FROM barcode_local_blocks WHERE installation_id=?',
          variables: [Variable(installationId)],
        )
        .get();
    var total = 0;
    for (final r in rows) {
      final b = r.data;
      final id = b['block_id'];
      if (water.containsKey(id)) {
        total += max<int>(
          0,
          (b['range_end'] as int) -
              max<int>(b['next_value'] as int, water[id] as int) +
              1,
        );
      }
    }
    return total;
  });
  @override
  Future<String?> pendingRequest(String kind) => _locked((s, _) async {
    final rows = await db
        .customSelect(
          'SELECT request_id FROM barcode_requests WHERE installation_id=? AND kind=? AND completed=0 ORDER BY rowid',
          variables: [Variable(installationId), Variable(kind)],
        )
        .get();
    final requests = s['requests'] as Map? ?? const {};
    for (final row in rows) {
      final id = row.read<String>('request_id');
      if (requests[id] == kind) return id;
      // A copied DB cannot replay an intent whose external identity it lacks.
      await db.customStatement(
        'UPDATE barcode_requests SET completed=1 WHERE request_id=?',
        [id],
      );
    }
    return null;
  });
  @override
  Future<String> createRequest(String kind) => _locked((s, save) async {
    final requests = Map<String, Object?>.from(
      s['requests'] as Map? ?? const {},
    );
    final rows = await db
        .customSelect(
          'SELECT request_id FROM barcode_requests WHERE installation_id=? AND kind=? AND completed=0 ORDER BY rowid',
          variables: [Variable(installationId), Variable(kind)],
        )
        .get();
    for (final row in rows) {
      final id = row.read<String>('request_id');
      if (requests[id] == kind) return id;
    }
    final id = const Uuid().v4();
    requests[id] = kind;
    s['requests'] = requests;
    await save();
    await db.customStatement(
      'INSERT INTO barcode_requests(request_id,installation_id,kind) VALUES(?,?,?)',
      [id, installationId, kind],
    );
    return id;
  });
  void _validate(Map<String, Object?> b, String kind) {
    final start = int.tryParse('${b['range_start']}'),
        end = int.tryParse('${b['range_end']}');
    if (b['installation_id'] != installationId ||
        b['kind'] != kind ||
        b['block_id'] is! String ||
        start == null ||
        end == null ||
        start < 1 ||
        end > barcodeLimit ||
        end - start != (kind == 'block' ? 999 : 0)) {
      throw const FormatException('Reserva incompatible.');
    }
  }

  @override
  Future<void> acceptBlock(String request, Map<String, Object?> b) => _locked((
    s,
    save,
  ) async {
    if ((s['requests'] as Map?)?[request] != 'block') {
      throw StateError('Solicitud de otra instalación física.');
    }
    _validate(b, 'block');
    final id = b['block_id'] as String;
    final start = int.parse('${b['range_start']}');
    final end = int.parse('${b['range_end']}');
    final water = Map<String, Object?>.from(s['watermarks'] as Map);
    if (!water.containsKey(id)) {
      // New response only. A replay of a completed block cannot reauthorize a clone.
      final pending = await db
          .customSelect(
            'SELECT request_id FROM barcode_requests WHERE request_id=? AND completed=0',
            variables: [Variable(request)],
          )
          .getSingleOrNull();
      if (pending == null) throw StateError('Bloque sin solicitud pendiente.');
      water[id] = start;
      s['watermarks'] = water;
      await save();
    }
    await db.customStatement(
      'INSERT OR IGNORE INTO barcode_local_blocks VALUES(?,?,?,?,?)',
      [id, installationId, start, end, start],
    );
    await db.customStatement(
      'UPDATE barcode_requests SET completed=1,response_json=? WHERE request_id=?',
      [jsonEncode(b), request],
    );
  });
  @override
  Future<String> acceptSingle(String request, Map<String, Object?> b) =>
      _locked((s, save) async {
        if ((s['requests'] as Map?)?[request] != 'single') {
          throw StateError('Solicitud de otra instalación física.');
        }
        _validate(b, 'single');
        final code = serverBarcode(int.parse('${b['range_start']}'));
        if (b['barcode'] != code) {
          throw const FormatException('Código incompatible.');
        }
        final water = Map<String, Object?>.from(s['watermarks'] as Map);
        if (water.containsKey(request)) {
          // The result may have been displayed before an older DB was restored.
          await db.customStatement(
            'UPDATE barcode_requests SET completed=1,response_json=? WHERE request_id=?',
            [jsonEncode(b), request],
          );
          return ''; // Commit retirement before reporting the restored intent.
        }
        water[request] = code;
        s['watermarks'] = water;
        await save();
        await _issue(code);
        await db.customStatement(
          'UPDATE barcode_requests SET completed=1,response_json=? WHERE request_id=?',
          [jsonEncode(b), request],
        );
        return code;
      }).then((code) {
        if (code.isEmpty) {
          throw StateError(
            'Reserva consumida antes de restaurar. Vuelve a generar.',
          );
        }
        return code;
      });
}
