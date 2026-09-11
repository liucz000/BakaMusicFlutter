import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';

/// 启动阶段埋点：仅在 `--dart-define=BAKA_STARTUP_TRACE=true` 时输出。
///
/// Times are relative to Dart main(), not Android process launch or rasterization.
class StartupTrace {
  StartupTrace._();

  static const bool enabled = bool.fromEnvironment('BAKA_STARTUP_TRACE');
  static final Stopwatch _clock = Stopwatch();
  static final List<Map<String, Object?>> _spans = [];

  /// 进程入口的第一件事。之后所有 `atMs` 都是相对它的偏移。
  static void begin() {
    if (!enabled) return;
    _spans.clear();
    _clock
      ..reset()
      ..start();
    debugPrint(
      'BAKA_STARTUP_PHASE ${jsonEncode({'phase': 'begin', 'atMs': 0})}',
    );
  }

  /// 开始一段，返回的句柄用 [StartupSpan.end] 收尾。
  static StartupSpan start(
    String phase, {
    Map<String, Object?> extra = const {},
  }) {
    if (!enabled) return StartupSpan._disabled();
    return StartupSpan._(phase, extra, Stopwatch()..start());
  }

  /// 包住一个 Future，成功或失败都记一段。可以 `unawaited` 使用。
  static Future<T> stage<T>(String phase, Future<T> Function() body) async {
    if (!enabled) return body();
    final span = start(phase);
    try {
      return await body();
    } finally {
      span.end();
    }
  }

  /// 一次性的瞬间阶段，例如「已把启动屏交给引擎」。
  static void mark(String phase, {Map<String, Object?> extra = const {}}) {
    if (!enabled) return;
    _emit({'phase': phase, 'atMs': _atMs, ...extra});
  }

  /// 汇总一行，便于把 Dart 侧读数与 Rust 侧 `__startupProfile` 对照。
  static void summary({Map<String, Object?> extra = const {}}) {
    if (!enabled) return;
    _emit({'phase': 'summary', 'atMs': _atMs, ...extra, 'spans': _spans});
  }

  static double get _atMs => _clock.elapsedMicroseconds / 1000;

  static void emit(String phase, double? ms, Map<String, Object?> extra) {
    if (!enabled) return;
    final entry = <String, Object?>{
      'phase': phase,
      'atMs': _atMs,
      'ms': ?ms,
      ...extra,
    };
    _spans.add(entry);
    _emit(entry);
  }

  static void _emit(Map<String, Object?> entry) =>
      debugPrint('BAKA_STARTUP_PHASE ${jsonEncode(entry)}');
}

/// [StartupTrace.start] 返回的句柄。[end] 只生效一次。
class StartupSpan {
  StartupSpan._(this._phase, this._extra, this._watch);

  factory StartupSpan._disabled() => StartupSpan._('', const {}, null);

  final String _phase;
  final Map<String, Object?> _extra;
  final Stopwatch? _watch;
  bool _ended = false;

  void end({Map<String, Object?> extra = const {}}) {
    if (_ended) return;
    _ended = true;
    final watch = _watch;
    if (watch == null) return;
    StartupTrace.emit(_phase, watch.elapsedMicroseconds / 1000, {
      ..._extra,
      ...extra,
    });
  }
}
