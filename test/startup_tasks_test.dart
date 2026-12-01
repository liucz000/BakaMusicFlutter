import 'dart:async';

import 'package:baka_music/core/startup_tasks.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('independent startup overlaps waits instead of adding them', (
    tester,
  ) async {
    Map<String, Future<void> Function()> stages() => {
      'log': () => Future<void>.delayed(const Duration(milliseconds: 120)),
      'inbox': () => Future<void>.delayed(const Duration(milliseconds: 80)),
      'preferences': () =>
          Future<void>.delayed(const Duration(milliseconds: 160)),
    };
    Future<Duration> measure(Future<void> Function() start) async {
      final began = tester.binding.clock.now();
      var done = false;
      final pending = start().then((_) => done = true);
      await tester.pump();
      for (var i = 0; i < 50 && !done; i++) {
        await tester.pump(const Duration(milliseconds: 10));
      }
      expect(done, isTrue, reason: 'all startup work must settle');
      await pending;
      return tester.binding.clock.now().difference(began);
    }

    final serial = await measure(() async {
      for (final stage in stages().values) {
        await stage();
      }
    });
    final concurrent = await measure(
      () => StartupTasks.runIndependent(stages()),
    );
    expect(serial, const Duration(milliseconds: 360));
    expect(concurrent, const Duration(milliseconds: 160));
  });

  for (final synchronous in [false, true]) {
    test(
      'independent failure settles peers and retains stack: sync=$synchronous',
      () async {
        final held = Completer<void>();
        final error = StateError('startup failed');
        final stack = StackTrace.current;
        var peerStarted = false;
        var finished = false;
        final pending = StartupTasks.runIndependent({
          'failed': () {
            if (synchronous) Error.throwWithStackTrace(error, stack);
            return Future<void>.error(error, stack);
          },
          'held': () {
            peerStarted = true;
            return held.future;
          },
        });
        final observed = pending.then<void>(
          (_) => fail('expected startup failure'),
          onError: (Object caught, StackTrace caughtStack) {
            expect(caught, same(error));
            expect(caughtStack.toString(), stack.toString());
            finished = true;
          },
        );
        await Future<void>.delayed(Duration.zero);
        expect(peerStarted, isTrue);
        expect(finished, isFalse);
        held.complete();
        await observed;
        expect(finished, isTrue);
      },
    );
  }

  for (final online in [false, true]) {
    test(
      'shared lyrics await restored playback and optional downloads: online=$online',
      () async {
        final tasks = StartupTasks();
        final restored = Completer<void>();
        final downloaded = Completer<void>();
        var lyricStarts = 0, downloadStarts = 0;
        final startup = tasks.restorePlaybackServices(
          restorePlayback: () => restored.future,
          openDownloads: online
              ? () {
                  downloadStarts++;
                  return downloaded.future;
                }
              : null,
          initializeBluetoothLyrics: () async {
            lyricStarts++;
          },
        );
        await Future<void>.delayed(Duration.zero);
        expect(lyricStarts, 0);
        expect(downloadStarts, online ? 1 : 0);
        restored.complete();
        await Future<void>.delayed(Duration.zero);
        if (online) expect(lyricStarts, 0);
        downloaded.complete();
        await startup;
        expect(lyricStarts, 1);
      },
    );
  }

  test(
    'failed playback restore settles downloads without starting lyrics',
    () async {
      final tasks = StartupTasks();
      final downloads = Completer<void>();
      final failure = StateError('restore failed');
      var lyricStarts = 0;
      final startup = tasks.restorePlaybackServices(
        restorePlayback: () async => throw failure,
        openDownloads: () => downloads.future,
        initializeBluetoothLyrics: () async {
          lyricStarts++;
        },
      );
      final assertion = expectLater(startup, throwsA(same(failure)));
      await Future<void>.delayed(Duration.zero);
      expect(lyricStarts, 0);
      downloads.complete();
      await assertion;
      expect(lyricStarts, 0);
    },
  );
  test('guards early failures while another startup task is pending', () async {
    final tasks = StartupTasks();
    final pending = Completer<int>();
    final first = tasks.guard('slow', () => pending.future);
    final error = StateError('fast failure');
    final stack = StackTrace.current;
    final second = tasks.guard<int>('fast', () => Future.error(error, stack));
    final third = tasks.guard<int>(
      'also fails',
      () async => throw StateError('later'),
    );
    // An unobserved error here would be caught by the test zone.
    await Future<void>.delayed(Duration.zero);
    pending.complete(42);
    expect(await first, 42);
    expect(await second, isNull);
    expect(await third, isNull);
    try {
      tasks.throwFirst();
      fail('expected startup failure');
    } catch (caught, caughtStack) {
      expect(caught, same(error));
      expect(caughtStack.toString(), stack.toString());
    }
  });

  test('guards synchronous throws and accepts successful void tasks', () async {
    final success = StartupTasks();
    await success.guard<void>('ready', () async {});
    expect(success.throwFirst, returnsNormally);
    final failure = StartupTasks();
    await failure.guard<void>('broken', () => throw StateError('sync'));
    expect(failure.throwFirst, throwsStateError);
  });
}
