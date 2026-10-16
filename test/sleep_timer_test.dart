import 'dart:async';

import 'package:baka_music/services/sleep_timer_service.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('not ready and invalid durations never arm a timer', () {
    final commands = <int>[];
    final timer = SleepTimerService(
      command: (value) {
        commands.add(value);
        return 60000;
      },
    );
    addTearDown(timer.dispose);
    expect(() => timer.start(30), throwsStateError);
    timer.onElapsed = () async {};
    expect(() => timer.start(0), throwsRangeError);
    expect(() => timer.start(181), throwsRangeError);
    expect(commands, isEmpty);
    expect(timer.remaining, isNull);
  });

  test(
    'one shared countdown replaces and cancels without stopping playback',
    () async {
      var left = 60000;
      var stopped = 0;
      final commands = <int>[];
      final timer =
          SleepTimerService(
              command: (value) {
                commands.add(value);
                return value > 0 ? value * 60000 : left;
              },
            )
            ..onElapsed = () async {
              stopped++;
            };
      addTearDown(timer.dispose);
      timer.start(30);
      expect(timer.remaining, const Duration(minutes: 30));
      timer.start(15);
      expect(timer.remaining, const Duration(minutes: 15));
      left = 42000;
      await timer.check();
      expect(timer.remaining, const Duration(seconds: 42));
      timer.cancel();
      await timer.check();
      expect(timer.remaining, isNull);
      expect(commands, [30, 15, 0, -1]);
      expect(stopped, 0);
    },
  );

  test(
    'expiration runs once and blocks restart until stopping completes',
    () async {
      var stopped = 0;
      final finish = Completer<void>();
      final timer = SleepTimerService(command: (value) => value > 0 ? 60000 : 0)
        ..onElapsed = () {
          stopped++;
          return finish.future;
        };
      addTearDown(timer.dispose);
      timer.start(1);
      final pending = timer.check();
      expect(timer.busy, isTrue);
      expect(timer.remaining, isNull);
      timer.start(30);
      timer.cancel();
      await timer.check();
      expect(stopped, 1);
      finish.complete();
      await pending;
      expect(timer.busy, isFalse);
      expect(timer.error, isNull);
      timer.start(15);
      expect(timer.remaining, isNotNull);
    },
  );

  test(
    'resume immediately checks deadline and catches shutdown failures',
    () async {
      final timer = SleepTimerService(command: (value) => value > 0 ? 60000 : 0)
        ..onElapsed = () async {
          throw StateError('private error');
        };
      addTearDown(timer.dispose);
      timer.start(1);
      timer.didChangeAppLifecycleState(AppLifecycleState.resumed);
      await Future<void>.delayed(Duration.zero);
      expect(timer.error, '定时停止未完成，请手动停止播放');
      expect(timer.remaining, isNull);
      expect(timer.busy, isFalse);
    },
  );

  test('native polling failure still attempts to stop playback', () async {
    var stopped = 0;
    final timer =
        SleepTimerService(
            command: (value) {
              if (value == 0) throw StateError('native unavailable');
              return 60000;
            },
          )
          ..onElapsed = () async {
            stopped++;
          };
    addTearDown(timer.dispose);
    timer.start(1);
    await timer.check();
    expect(stopped, 1);
    expect(timer.remaining, isNull);
  });

  testWidgets('countdown fires with no settings or player page mounted', (
    tester,
  ) async {
    var stopped = 0;
    final timer = SleepTimerService(command: (value) => value > 0 ? 1000 : 0)
      ..onElapsed = () async {
        stopped++;
      };
    await tester.pumpWidget(const SizedBox());
    timer.start(1);
    await tester.pump(const Duration(seconds: 1));
    expect(stopped, 1);
    await tester.pump(const Duration(seconds: 3));
    expect(stopped, 1);
    timer.dispose();
  });
}
