import 'dart:async';
import 'dart:convert';
import 'dart:ui';

import 'package:flutter/foundation.dart';
import 'package:flutter/scheduler.dart';

/// Opt-in, log-only diagnostics: no overlay and no per-frame widget rebuilds.
void startFrameDiagnostics() {
  if (!const bool.fromEnvironment('BAKA_FRAME_TRACE')) return;
  final frames = <FrameTiming>[];
  SchedulerBinding.instance.addTimingsCallback(frames.addAll);
  Timer.periodic(const Duration(seconds: 2), (_) {
    if (frames.isEmpty) return;
    final hz = PlatformDispatcher.instance.views.first.display.refreshRate;
    final budget = 1000 / (hz > 0 ? hz : 60);
    final build =
        frames.map((f) => f.buildDuration.inMicroseconds / 1000).toList()
          ..sort();
    final raster =
        frames.map((f) => f.rasterDuration.inMicroseconds / 1000).toList()
          ..sort();
    double p95(List<double> list) => list[((list.length - 1) * .95).round()];
    debugPrint(
      'BAKA_FRAME_STATS ${jsonEncode({'mode': kProfileMode
          ? 'profile'
          : kDebugMode
          ? 'debug'
          : 'release', 'time': DateTime.now().toIso8601String(), 'frames': frames.length, 'hz': hz, 'buildP95ms': p95(build), 'rasterP95ms': p95(raster), 'buildMaxms': build.last, 'rasterMaxms': raster.last, 'overBudget': frames.where((f) => f.buildDuration.inMicroseconds / 1000 > budget || f.rasterDuration.inMicroseconds / 1000 > budget).length})}',
    );
    frames.clear();
  });
}
