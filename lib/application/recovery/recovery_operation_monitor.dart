import 'dart:async';
import 'dart:io';
import 'recovery_cancellation.dart';
import 'recovery_transport.dart';

/// Polls reads after a lost response; never repeats a publication automatically.
class RecoveryOperationMonitor {
  const RecoveryOperationMonitor({this.interval = const Duration(seconds: 2)});
  final Duration interval;

  Future<Map<String, Object?>> wait({
    required String kind,
    required RecoveryCancellation cancellation,
    required Future<Map<String, Object?>> Function() progress,
    required Future<void> Function(bool disconnected) onConnection,
    Future<Map<String, Object?>> Function()? submit,
  }) async {
    cancellation.check();
    Map<String, Object?>? result;
    Object? failure;
    var finished = submit == null;
    var interruptionReported = false;
    if (submit != null) {
      // Attach both handlers immediately, including when the view is disposed.
      unawaited(
        Future.sync(submit).then(
          (value) {
            result = value;
            finished = true;
          },
          onError: (Object error) {
            failure = error;
            finished = true;
          },
        ),
      );
    }
    for (;;) {
      cancellation.check();
      if (result != null) return result!;
      final error = failure;
      if (error != null && !_interrupted(error) && !_busy(error)) throw error;
      if (error != null && !interruptionReported) {
        interruptionReported = true;
        await onConnection(_interrupted(error));
      }
      await Future<void>.delayed(interval);
      cancellation.check();
      if (result != null) return result!;
      final responseError = failure;
      if (responseError != null &&
          !_interrupted(responseError) &&
          !_busy(responseError)) {
        throw responseError;
      }
      try {
        final current = await progress();
        await onConnection(false);
        final operation = current['operation'] as Map?;
        if (operation?['status'] == 'failed' && operation?['kind'] == kind) {
          final error = operation!['error'] as Map;
          throw RecoveryTransportFailure(
            error['status'] as int,
            error['code'] as String,
          );
        }
        final state = current['state'];
        if (['completed', 'aborted', 'failed_validation'].contains(state) ||
            (kind == 'validate' && state == 'ready_to_commit')) {
          return current;
        }
        if (finished && operation?['status'] != 'running') {
          // A restart/rollback or a server without telemetry requires review.
          // Never infer publication success or silently resend the write.
          throw const RecoveryOperationUnconfirmed();
        }
      } catch (error) {
        if (!_interrupted(error)) rethrow;
        await onConnection(true);
      }
    }
  }

  bool _interrupted(Object error) =>
      error is RecoveryConnectionInterrupted ||
      error is TimeoutException ||
      error is SocketException;
  bool _busy(Object error) =>
      error is RecoveryTransportFailure &&
      error.code == 'recovery_operation_in_progress';
}

class RecoveryOperationUnconfirmed implements Exception {
  const RecoveryOperationUnconfirmed();
}
