import 'sync_problem.dart';
import 'sync_queue_entry.dart';

class SyncLocalStatus {
  const SyncLocalStatus({
    required this.pending,
    required this.problems,
    this.entries = const [],
  });

  final int pending;
  final List<SyncProblem> problems;
  final List<SyncQueueEntry> entries;
}
