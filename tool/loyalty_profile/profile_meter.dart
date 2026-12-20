import 'dart:developer';
import 'dart:ui';

import 'package:flutter/scheduler.dart';

/// Frames reales del engine profile, correlacionados con ventanas Timeline.now.
class ProfileMeter {
  final frames = <Map<String, int>>[];
  final windows = <Map<String, Object?>>[];
  final _markers = <int>[];

  void start() => SchedulerBinding.instance.addTimingsCallback(_timings);
  void stop() => SchedulerBinding.instance.removeTimingsCallback(_timings);

  void _timings(List<FrameTiming> timings) {
    for (final t in timings) {
      frames.add({
        'vsync_us': t.timestampInMicroseconds(FramePhase.vsyncStart),
        'build_us': t.buildDuration.inMicroseconds,
        'raster_us': t.rasterDuration.inMicroseconds,
        'total_us': t.totalSpan.inMicroseconds,
      });
    }
  }

  void begin() => _markers.add(Timeline.now);
  void end(String label, {Map<String, Object?> details = const {}}) {
    windows.add({
      'scenario': label,
      'start_us': _markers.removeLast(),
      'end_us': Timeline.now,
      ...details,
    });
  }

  Map<String, Object?> report(double refreshRate) {
    final budget = 1000000 / refreshRate;
    final all = frames
      ..sort((a, b) => a['vsync_us']!.compareTo(b['vsync_us']!));
    final summaries = <Map<String, Object?>>[];
    for (final w in windows) {
      final start = w['start_us'] as int, end = w['end_us'] as int;
      final selected = all
          .where((f) => f['vsync_us']! >= start && f['vsync_us']! <= end)
          .toList();
      final gaps = <int>[];
      for (var i = 1; i < all.length; i++) {
        if (all[i - 1]['vsync_us']! >= start && all[i]['vsync_us']! <= end) {
          gaps.add(all[i]['vsync_us']! - all[i - 1]['vsync_us']!);
        }
      }
      summaries.add({
        ...w,
        'latency_us': end - start,
        'frames': selected.length,
        // Expone el retraso inicial aunque el frame anterior esté fuera de la
        // ventana; no atribuye a la acción un gap que comenzó en preparación.
        'start_to_first_frame_us': selected.isEmpty
            ? null
            : selected.first['vsync_us']! - start,
        'build': _stats(selected.map((f) => f['build_us']!).toList()),
        'raster': _stats(selected.map((f) => f['raster_us']!).toList()),
        'frame_gap': _stats(gaps),
        'build_over_display_budget': selected
            .where((f) => f['build_us']! > budget)
            .length,
        'raster_over_display_budget': selected
            .where((f) => f['raster_us']! > budget)
            .length,
        'gaps_over_1_5_display_intervals': gaps
            .where((g) => g > budget * 1.5)
            .length,
      });
    }
    return {
      'refresh_hz': refreshRate,
      'display_budget_us': budget,
      'summaries': summaries,
      'raw_frames': frames,
    };
  }

  static Map<String, num> _stats(List<int> values) {
    if (values.isEmpty) return {'n': 0};
    values.sort();
    int at(double p) => values[((values.length - 1) * p).round()];
    return {
      'n': values.length,
      'min_us': values.first,
      'p50_us': at(.5),
      'p95_us': at(.95),
      'p99_us': at(.99),
      'max_us': values.last,
    };
  }
}
