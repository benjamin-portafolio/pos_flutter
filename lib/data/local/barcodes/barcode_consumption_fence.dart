import 'package:path_provider/path_provider.dart';
import 'dart:convert';
import 'dart:io';
import 'package:uuid/uuid.dart';

/// Non-backed-up local ledger. Written BEFORE SQLite consumption, so restoring
/// an older database may waste numbers but cannot move this high watermark back.
/// A database copied without this file cannot spend its old blocks.
class BarcodeConsumptionFence {
  BarcodeConsumptionFence(File file) : _file = file;
  BarcodeConsumptionFence.forApp() : _file = null;
  final File? _file;
  static final _queues = <String, Future<void>>{};
  Future<T> locked<T>(
    Future<T> Function(Map<String, Object?> state, Future<void> Function() save)
    action,
  ) async {
    final key = _file?.path ?? 'application';
    final previous = _queues[key] ?? Future<void>.value();
    final result = previous.then((_) => _withFileLock(action));
    _queues[key] = result.then<void>(
      (_) {},
      onError: (Object _, StackTrace _) {},
    );
    return result;
  }

  Future<T> _withFileLock<T>(
    Future<T> Function(Map<String, Object?>, Future<void> Function()) action,
  ) async {
    final file =
        _file ??
        File(
          '${(await getApplicationSupportDirectory()).path}/barcode-consumption.json',
        );
    await file.parent.create(recursive: true);
    final lock = await File('${file.path}.lock').open(mode: FileMode.append);
    await lock.lock(FileLock.exclusive);
    try {
      final state = await file.exists()
          ? Map<String, Object?>.from(
              jsonDecode(await file.readAsString()) as Map,
            )
          : <String, Object?>{
              'epoch': const Uuid().v4(),
              'watermarks': <String, Object?>{},
            };
      Future<void> save() async {
        final temp = File('${file.path}.new');
        await temp.writeAsString(jsonEncode(state), flush: true);
        await temp.rename(file.path);
      }

      return await action(state, save);
    } finally {
      await lock.unlock();
      await lock.close();
    }
  }
}
