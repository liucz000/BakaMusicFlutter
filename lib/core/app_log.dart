import 'dart:async';
import 'dart:convert';
import 'dart:ffi';
import 'dart:io';
import 'dart:isolate';
import 'dart:ui';

import 'package:ffi/ffi.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';

import '../rust/native_library.dart';

typedef LogCommand = Future<Map<String, dynamic>> Function(
  Map<String, Object?>,
);

/// Flutter adapters only. Rust owns redaction, retention, persistence and search.
class AppLog {
  AppLog({LogCommand? command}) : _command = command ?? nativeLogCommand;
  static final instance = AppLog().._accepting = false;
  bool _accepting = true;
  bool _flushQueued = false;
  final LogCommand _command;
  final _pending = <Map<String, Object?>>[];
  Future<void> _tail = Future.value();
  Future<void>? _initializing;
  Timer? _batchTimer;
  Process? _logcat;
  String environment = '';
  String? failure;
  int dropped = 0;

  // Filter in logcat before decoding/allocating strings on Flutter's UI isolate.
  // Keep crash stacks (including DEBUG tombstone lines), jank reports and the
  // app's media-session evidence alongside all platform warnings/errors.
  static const _platformLogLevels = {
    '*': 'W',
    'AndroidRuntime': 'V',
    'DEBUG': 'V',
    'libc': 'I',
    'Choreographer': 'I',
    'BakaMediaSession': 'I',
    'flutter': 'S',
    'RustStdoutStderr': 'S',
  };
  static final _platformLogPattern = RegExp(
    r'^\d\d-\d\d\s+[\d:.]+\s+\d+\s+\d+\s+([VDIWEF])\s+([^:]+):\s?(.*)$',
  );

  @visibleForTesting
  void recordPlatformLine(String line) {
    final match = _platformLogPattern.firstMatch(line);
    if (match == null) return;
    final tag = match[2]!.trim();
    final severity = match[1]!;
    final minimum = _platformLogLevels[tag] ?? _platformLogLevels['*']!;
    // Also guard here so replayed/buffered vendor output follows the same policy.
    const levels = 'VDIWEFS';
    if (levels.indexOf(severity) < levels.indexOf(minimum)) return;
    record(
      match[3]!,
      tag: tag,
      category: severity == 'F' || tag == 'AndroidRuntime'
          ? 'crash'
          : 'platform',
      level: switch (severity) {
        'E' || 'F' => 'ERROR',
        'W' => 'WARN',
        'D' || 'V' => 'DEBUG',
        _ => 'INFO',
      },
    );
  }

  Future<void> initialize({String? databasePath}) {
    if (_initializing != null) return _initializing!;
    final storageReady = Completer<void>();
    // Install before any asynchronous setup: startup debug/error hooks can flush
    // while native initialization is still running. Keep using the bounded tail.
    _tail = _tail.then((_) => storageReady.future);
    return _initializing = _initialize(databasePath, storageReady);
  }

  Future<void> _initialize(String? path, Completer<void> storageReady) async {
    _accepting = true;
    try {
      final database =
          path ??
          p.join(
            (await getApplicationSupportDirectory()).path,
            'diagnostics',
            'logs.sqlite',
          );
      await Directory(p.dirname(database)).create(recursive: true);
      await _command({'op': 'init', 'path': database});
    } catch (_) {
      // Logging cannot prevent playback/bootstrap, even with unavailable storage.
      failure = '日志存储不可用，当前记录可能无法保留';
    } finally {
      // Release on failure too, and before our own flush to avoid waiting on self.
      storageReady.complete();
    }
    environment =
        '${Platform.operatingSystem} ${Platform.operatingSystemVersion}\n'
        '${kReleaseMode ? 'release' : 'debug/profile'}';
    try {
      final info = await PackageInfo.fromPlatform();
      environment =
          'BakaMusic ${info.version}+${info.buildNumber}\n$environment';
    } catch (_) {
      // Package metadata is optional and does not indicate a storage failure.
    }
    record('应用启动', category: 'app', tag: 'Startup', detail: environment);
    await flush();
    if (Platform.isAndroid) unawaited(_startLogcat());
  }

  void record(
    String message, {
    String level = 'INFO',
    String category = 'app',
    String tag = 'App',
    Object? error,
    StackTrace? stack,
    String? detail,
  }) {
    if (!_accepting) return;
    if (_pending.length >= 256) {
      _pending.removeAt(0);
      dropped++;
    }
    _pending.add({
      'level': level,
      'category': category,
      'tag': tag,
      'message': message.length > 16384 ? message.substring(0, 16384) : message,
      'detail': [
        ?detail,
        if (error != null) '$error',
        if (stack != null) '$stack',
      ].join('\n').characters.take(8192).toString(),
    });
    if (level == 'ERROR') {
      unawaited(flush());
    } else {
      _batchTimer ??= Timer(const Duration(milliseconds: 250), () {
        _batchTimer = null;
        unawaited(flush());
      });
    }
  }

  /// Serialize commands so export/clear cannot race previously queued writes.
  Future<Map<String, dynamic>> command(Map<String, Object?> request) async {
    await flush();
    final result = Completer<Map<String, dynamic>>();
    _tail = _tail.then((_) async {
      try {
        result.complete(await _command(request));
      } catch (error, stack) {
        result.completeError(error, stack);
      }
    });
    return result.future;
  }

  Future<void> flush() {
    _batchTimer?.cancel();
    _batchTimer = null;
    if (_pending.isEmpty || _flushQueued) return _tail;
    _flushQueued = true;
    _tail = _tail.then((_) async {
      final batch = List<Map<String, Object?>>.of(_pending);
      _pending.clear();
      // One running batch and at most one queued batch, even for error storms.
      _flushQueued = false;
      try {
        await _command({'op': 'append', 'entries': batch});
      } catch (_) {
        failure = '日志写入失败，请重试或导出现有记录';
        dropped += batch.length;
      }
    });
    return _tail;
  }

  Future<void> _startLogcat() async {
    try {
      _logcat = await Process.start('logcat', [
        '--pid=$pid',
        '-v',
        'threadtime',
        '-T',
        '1',
        ..._platformLogLevels.entries.map(
          (entry) => '${entry.key}:${entry.value}',
        ),
      ]);
      _logcat!.stdout
          .transform(utf8.decoder)
          .transform(const LineSplitter())
          .listen(
            recordPlatformLine,
            onError: (Object error) {
              record('系统日志读取中断', level: 'WARN', tag: 'Logcat');
            },
          );
      // Drain stderr; do not pipe diagnostics back into logcat.
      unawaited(_logcat!.stderr.drain<void>());
      final code = await _logcat!.exitCode;
      record('系统日志采集已停止 ($code)', level: 'WARN', tag: 'Logcat');
    } catch (_) {
      record('系统日志不可用，应用日志仍可查看', level: 'WARN', tag: 'Logcat');
    }
  }

  Future<void> dispose() async {
    _accepting = false;
    _logcat?.kill();
    await flush();
  }
}

Future<Map<String, dynamic>> nativeLogCommand(Map<String, Object?> request) =>
    Isolate.run(() {
      final lib = bakaNativeLibrary;
      final invoke = lib
          .lookupFunction<
            Pointer<Utf8> Function(Pointer<Utf8>),
            Pointer<Utf8> Function(Pointer<Utf8>)
          >('baka_diagnostics');
      final free = lib
          .lookupFunction<
            Void Function(Pointer<Utf8>),
            void Function(Pointer<Utf8>)
          >('baka_string_free');
      final input = jsonEncode(request).toNativeUtf8();
      try {
        final output = invoke(input);
        if (output == nullptr) throw StateError('Diagnostics command failed');
        try {
          return (jsonDecode(output.toDartString()) as Map)
              .cast<String, dynamic>();
        } finally {
          free(output);
        }
      } finally {
        malloc.free(input);
      }
    });

/// Installs once in the main isolate; preserves Flutter's normal error reporter.
void installAppLogHooks() {
  if (_hooksInstalled) return;
  _hooksInstalled = true;
  final previousFlutter = FlutterError.onError;
  FlutterError.onError = (details) {
    AppLog.instance.record(
      'Flutter 异常',
      level: 'ERROR',
      category: 'crash',
      tag: details.library ?? 'Flutter',
      error: details.exception,
      stack: details.stack,
    );
    previousFlutter?.call(details);
  };
  final previousPlatform = PlatformDispatcher.instance.onError;
  PlatformDispatcher.instance.onError = (error, stack) {
    AppLog.instance.record(
      '未处理异常',
      level: 'ERROR',
      category: 'crash',
      tag: 'Dart',
      error: error,
      stack: stack,
    );
    return previousPlatform?.call(error, stack) ?? false;
  };
  final previousPrint = debugPrint;
  debugPrint = (message, {wrapWidth}) {
    if (message != null) {
      AppLog.instance.record(message, level: 'DEBUG', tag: 'Flutter');
    }
    previousPrint(message, wrapWidth: wrapWidth);
  };
  WidgetsBinding.instance.addObserver(_LogLifecycleObserver());
}

bool _hooksInstalled = false;

class _LogLifecycleObserver extends WidgetsBindingObserver {
  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    AppLog.instance.record(state.name, tag: 'Lifecycle');
    if (state != AppLifecycleState.resumed) unawaited(AppLog.instance.flush());
  }
}
