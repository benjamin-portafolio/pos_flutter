import 'dart:convert';
import 'dart:io';
import 'package:crypto/crypto.dart';
import '../../../application/device_names/contracts/validation.dart' as c;
import '../../../application/device_names/device_names_state.dart';
import 'device_atomic_replace.dart';

/// Same-volume staged/last-valid recovery, checksum, OS lock and isolate exclusion.
/// The hook is for crash-injection tests, after each durable boundary.
class DurableDeviceFile {
  DurableDeviceFile(this.file, {required this.validate, this.afterBoundary});
  final File file;
  final void Function(Map<String, Object?>) validate;
  final Future<void> Function(String)? afterBoundary;
  static final _writers = <String, Future<void>>{};
  bool hadCorruption = false;

  Future<T> _locked<T>(Future<T> Function() action) async {
    final key = file.absolute.path;
    final previous = _writers[key] ?? Future<void>.value();
    final operation = previous.then((_) async {
      await file.parent.create(recursive: true);
      final lock = await File('$key.lock').open(mode: FileMode.append);
      try {
        await lock.lock(FileLock.blockingExclusive);
        return await action();
      } finally {
        await lock.unlock();
        await lock.close();
      }
    });
    final drained = operation.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    _writers[key] = drained;
    try {
      return await operation;
    } finally {
      if (identical(_writers[key], drained)) _writers.remove(key);
    }
  }

  Future<Map<String, Object?>?> read() => _locked(_read);
  Future<Map<String, Object?>?> _read() async {
    Map<String, Object?>? best;
    for (final suffix in ['', '.next', '.last-valid']) {
      final candidate = File('${file.path}$suffix');
      if (!await candidate.exists()) continue;
      try {
        final j = c.obj(jsonDecode(await candidate.readAsString()));
        final hash = j.remove('checksum');
        if (hash != deviceChecksum(j)) c.fail();
        c.decimal(j['write_revision']);
        validate(j);
        if (best == null ||
            BigInt.parse(j['write_revision'] as String) >
                BigInt.parse(best['write_revision'] as String)) {
          best = j;
        }
      } catch (_) {
        hadCorruption = true;
      }
    }
    return best;
  }

  Future<Map<String, Object?>> update(
    Map<String, Object?> Function(Map<String, Object?>?) change,
  ) => _locked(() async {
    final old = await _read();
    final next = change(old);
    next['write_revision'] = old == null
        ? '1'
        : nextDeviceRevision(old['write_revision'] as String);
    validate(next);
    // Preserve corrupt files before replacing, including staging after a torn write.
    for (final suffix in ['', '.next', '.last-valid']) {
      final f = File('${file.path}$suffix');
      if (await f.exists()) {
        try {
          final j = c.obj(jsonDecode(await f.readAsString()));
          final hash = j.remove('checksum');
          if (hash != deviceChecksum(j)) c.fail();
          validate(j);
        } catch (_) {
          await f.copy(
            '${f.path}.corrupt-${DateTime.now().microsecondsSinceEpoch}',
          );
        }
      }
    }
    final staged = File('${file.path}.next');
    await staged.writeAsString(
      deviceCanonical({...next, 'checksum': deviceChecksum(next)}),
      flush: true,
    );
    await afterBoundary?.call('staged');
    if (old != null) {
      final backup = File('${file.path}.previous-next');
      await backup.writeAsString(
        deviceCanonical({...old, 'checksum': deviceChecksum(old)}),
        flush: true,
      );
      await deviceAtomicReplace(backup, File('${file.path}.last-valid'));
    }
    await afterBoundary?.call('backup');
    await deviceAtomicReplace(staged, file);
    await afterBoundary?.call('replaced');
    return next;
  });
}

String deviceCanonical(Object? value) {
  Object? sort(Object? v) {
    if (v is Map) {
      final keys = v.keys.cast<String>().toList()..sort();
      return {for (final k in keys) k: sort(v[k])};
    }
    if (v is List) return v.map(sort).toList();
    return v;
  }

  return jsonEncode(sort(value));
}

String deviceChecksum(Object? value) =>
    sha256.convert(utf8.encode(deviceCanonical(value))).toString();
