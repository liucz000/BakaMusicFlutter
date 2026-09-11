import 'dart:async';

import 'package:baka_music/core/startup_tasks.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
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
