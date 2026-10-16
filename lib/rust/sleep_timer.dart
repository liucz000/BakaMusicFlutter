import 'dart:ffi';

import 'native_library.dart';

class NativeSleepTimer {
  static final _command = bakaNativeLibrary
      .lookupFunction<Int64 Function(Int32), int Function(int)>(
        'baka_sleep_timer',
      );

  static int command(int minutes) {
    final remaining = _command(minutes);
    if (remaining < -1) throw StateError('sleep_timer_unavailable');
    return remaining;
  }
}
