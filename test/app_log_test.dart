import 'dart:async';
import 'dart:io';

import 'package:baka_music/core/app_log.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'startup timer writes and exports wait for native initialization',
    () async {
      final directory = await Directory.systemTemp.createTemp('baka-log-init-');
      addTearDown(() => directory.delete(recursive: true));
      final initStarted = Completer<void>();
      final initHeld = Completer<void>();
      final appendStarted = Completer<void>();
      final appendHeld = Completer<void>();
      final requests = <Map<String, Object?>>[];
      final log = AppLog(
        command: (request) async {
          requests.add(request);
          if (request['op'] == 'init') {
            initStarted.complete();
            await initHeld.future;
          } else if (request['op'] == 'append' && !appendStarted.isCompleted) {
            appendStarted.complete();
            await appendHeld.future;
          }
          return {};
        },
      );
      addTearDown(() async {
        if (!initHeld.isCompleted) initHeld.complete();
        if (!appendHeld.isCompleted) appendHeld.complete();
        await log.dispose();
      });
      final initializing = log.initialize(
        databasePath: '${directory.path}/logs.sqlite',
      );
      expect(log.initialize(), same(initializing));
      await initStarted.future;
      var emptyFlushed = false;
      final emptyFlush = log.flush().then((_) => emptyFlushed = true);
      log.record('startup trace', level: 'DEBUG', tag: 'Flutter');
      // Exercise the actual timer path before issuing an explicit flush/read.
      await Future<void>.delayed(const Duration(milliseconds: 300));
      var exported = false;
      final exporting = log
          .command({'op': 'export'})
          .then((_) => exported = true);
      var read = false;
      final reading = log.command({'op': 'read'}).then((_) => read = true);
      await Future<void>.delayed(Duration.zero);
      expect(requests.map((r) => r['op']), ['init']);
      expect(emptyFlushed, false);
      expect(exported, false);
      expect(read, false);
      initHeld.complete();
      await appendStarted.future;
      expect(exported, false);
      expect(read, false);
      expect(
        (requests[1]['entries'] as List).first['message'],
        'startup trace',
      );
      appendHeld.complete();
      await Future.wait([initializing, emptyFlush, exporting, reading]);
      expect(emptyFlushed, true);
      expect(exported, true);
      expect(read, true);
      expect(requests.first['op'], 'init');
      expect(
        requests.map((r) => r['op']),
        containsAllInOrder(['append', 'export', 'read']),
      );
    },
  );

  test(
    'startup error storms stay bounded behind held initialization',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'baka-log-storm-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final initStarted = Completer<void>();
      final initHeld = Completer<void>();
      final entries = <Map<String, Object?>>[];
      final operations = <Object?>[];
      final log = AppLog(
        command: (request) async {
          operations.add(request['op']);
          if (request['op'] == 'init') {
            initStarted.complete();
            await initHeld.future;
          } else if (request['op'] == 'append') {
            entries.addAll(
              (request['entries'] as List).cast<Map<String, Object?>>(),
            );
          }
          return {};
        },
      );
      addTearDown(() async {
        if (!initHeld.isCompleted) initHeld.complete();
        await log.dispose();
      });
      final initializing = log.initialize(
        databasePath: '${directory.path}/logs.sqlite',
      );
      await initStarted.future;
      for (var i = 0; i < 1000; i++) {
        log.record('error $i', level: 'ERROR');
      }
      final flushing = log.flush();
      await Future<void>.delayed(Duration.zero);
      expect(operations, ['init']);
      expect(log.dropped, 744);
      initHeld.complete();
      await Future.wait([initializing, flushing]);
      final errors = entries
          .where((entry) => entry['level'] == 'ERROR')
          .toList();
      expect(errors.length, 256);
      expect(errors.first['message'], 'error 744');
      expect(errors.last['message'], 'error 999');
      expect(log.dropped, 744);
    },
  );

  test(
    'failed startup initialization releases queued writes and reads',
    () async {
      final directory = await Directory.systemTemp.createTemp('baka-log-fail-');
      addTearDown(() => directory.delete(recursive: true));
      final initStarted = Completer<void>();
      final initHeld = Completer<void>();
      final operations = <Object?>[];
      final log = AppLog(
        command: (request) async {
          operations.add(request['op']);
          if (request['op'] == 'init') {
            initStarted.complete();
            await initHeld.future;
            throw StateError('storage unavailable');
          }
          if (request['op'] == 'append') {
            throw StateError('storage unavailable');
          }
          return {'total': 0};
        },
      );
      addTearDown(() async {
        if (!initHeld.isCompleted) initHeld.complete();
        await log.dispose();
      });
      final initializing = log.initialize(
        databasePath: '${directory.path}/logs.sqlite',
      );
      await initStarted.future;
      log.record('startup error', level: 'ERROR');
      final reading = log.command({'op': 'read'});
      await Future<void>.delayed(Duration.zero);
      expect(operations, ['init']);
      initHeld.complete();
      expect((await reading)['total'], 0);
      await initializing;
      expect(log.failure, isNotNull);
      expect(
        log.dropped,
        2,
      ); // Startup error and the initializer's startup record.
      expect(operations, containsAllInOrder(['init', 'append', 'read']));
    },
  );

  test('platform noise cannot evict playback and fatal diagnostics', () async {
    final entries = <Map<String, Object?>>[];
    final log = AppLog(
      command: (request) async {
        if (request['op'] == 'append') {
          entries.addAll(
            (request['entries'] as List).cast<Map<String, Object?>>(),
          );
        }
        return {};
      },
    );
    void platform(String level, String tag, String message) =>
        log.recordPlatformLine(
          '11-13 12:00:00.001 14083 14084 $level $tag: $message',
        );
    log.record('playing', category: 'playback');
    for (var i = 0; i < 1000; i++) {
      platform('D', 'PipelineWatcher', 'pipelineFull: too many frames (4)');
      platform('I', 'MediaCodec', 'audio-debug-dec stats');
    }
    platform('I', 'Choreographer', 'Skipped 63 frames!');
    platform('W', 'LegacyMessageQueue', 'Handler on a dead thread');
    platform('I', 'BakaMediaSession', 'metadata capabilities');
    platform('E', 'AndroidRuntime', 'FATAL EXCEPTION: main');
    platform('D', 'AndroidRuntime', '  at test.Main.run(Main.java:1)');
    platform('F', 'libc', 'Fatal signal 11');
    platform('I', 'DEBUG', 'native tombstone backtrace');
    platform('E', 'flutter', 'already captured directly');
    platform('E', 'RustStdoutStderr', 'already structured');
    await log.flush();
    expect(log.dropped, 0);
    expect(entries.length, 8);
    expect(entries.first['category'], 'playback');
    expect(entries.where((entry) => entry['category'] == 'crash').length, 3);
    expect(entries.last['message'], 'native tombstone backtrace');
    await log.dispose();
  });

  test(
    'write storms are bounded and read/export wait for queued writes',
    () async {
      final requests = <Map<String, Object?>>[];
      final blocked = Completer<void>();
      final log = AppLog(
        command: (request) async {
          requests.add(request);
          if (requests.length == 1) await blocked.future;
          return {};
        },
      );
      log.record('first', level: 'ERROR');
      await Future<void>.delayed(Duration.zero);
      for (var i = 0; i < 1000; i++) {
        log.record('event $i', level: 'ERROR');
      }
      final exporting = log.command({'op': 'export'});
      blocked.complete();
      await exporting;
      final writes = requests.where((r) => r['op'] == 'append').toList();
      expect(writes.length, 2);
      expect((writes.last['entries'] as List).length, 256);
      expect(log.dropped, 744);
      expect(requests.last['op'], 'export');
      await log.dispose();
    },
  );

  test('logging failure is contained and later reads still work', () async {
    final log = AppLog(
      command: (r) async {
        if (r['op'] == 'append') throw StateError('disk full');
        return {'total': 0};
      },
    );
    log.record('failure', level: 'ERROR');
    expect((await log.command({'op': 'read'}))['total'], 0);
    expect(log.dropped, 1);
    expect(log.failure, isNotNull);
    await log.dispose();
  });

  test(
    'real native FFI persists redacted records and exposes filtered exports',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'baka-diagnostics-',
      );
      // The process-wide native store intentionally owns its SQLite connection.
      // Use a subprocess for restart/retention checks in the Rust tests.
      await nativeLogCommand({
        'op': 'init',
        'path': '${directory.path}/logs.sqlite',
      });
      await nativeLogCommand({'op': 'clear'});
      await nativeLogCommand({
        'op': 'append',
        'entries': [
          {
            'level': 'ERROR',
            'category': 'crash',
            'tag': 'Flutter',
            'message': 'failure token=do-not-export',
            'detail': 'stack needle',
          },
          {
            'level': 'INFO',
            'category': 'playback',
            'tag': 'Player',
            'message': 'ready',
          },
        ],
      });
      final result = await nativeLogCommand({'op': 'read', 'crashes': true});
      expect(result['persistent'], true);
      expect(result['matched'], 1);
      expect(result['entries'].toString(), isNot(contains('do-not-export')));
      final exported = await nativeLogCommand({
        'op': 'export',
        'query': 'needle',
      });
      expect(exported['text'], contains('stack needle'));
      expect(exported['text'], isNot(contains('do-not-export')));
      await nativeLogCommand({'op': 'clear'});
      expect((await nativeLogCommand({'op': 'read'}))['total'], 0);
    },
  );
}
