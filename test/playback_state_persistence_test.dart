import 'dart:async';
import 'dart:convert';

import 'package:baka_music/services/playback_state_persistence.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('captures snapshots immediately and serializes writes', () async {
    final playing = StreamController<bool>();
    final writes = <int>[];
    final gate = Completer<void>();
    var position = 42000;
    final persistence = PlaybackStatePersistence(
      snapshot: () => {'positionMs': position},
      playingStream: playing.stream,
      write: (encoded) async {
        await gate.future;
        writes.add(jsonDecode(encoded)['positionMs'] as int);
      },
    );
    final first = persistence.save();
    position = 43000;
    final second = persistence.save();
    gate.complete();
    await Future.wait([first, second]);
    expect(writes, [42000, 43000]);
    await persistence.dispose();
    await playing.close();
  });

  test('captures namespace and payload before delayed writes', () async {
    final playing = StreamController<bool>();
    final gate = Completer<void>();
    var key = PlaybackStatePersistence.localPrefsKey;
    var position = 1;
    final writes = <Map>[];
    final persistence = PlaybackStatePersistence(
      snapshot: () => {
        'writes': [
          {
            'key': key,
            'encoded': jsonEncode({'positionMs': position}),
          },
        ],
      },
      playingStream: playing.stream,
      write: (encoded) async {
        await gate.future;
        writes.add((jsonDecode(encoded)['writes'] as List).single as Map);
      },
    );
    final first = persistence.save();
    key = PlaybackStatePersistence.prefsKey;
    position = 2;
    final second = persistence.save();
    gate.complete();
    await Future.wait([first, second]);
    expect(writes.map((w) => w['key']), [
      PlaybackStatePersistence.localPrefsKey,
      PlaybackStatePersistence.prefsKey,
    ]);
    expect(
      writes.map((w) => jsonDecode(w['encoded'] as String)['positionMs']),
      [1, 2],
    );
    await persistence.dispose();
    await playing.close();
  });

  test('ignores unready state and recovers after a failed write', () async {
    final playing = StreamController<bool>();
    var ready = false;
    var attempts = 0;
    final persistence = PlaybackStatePersistence(
      snapshot: () => ready ? {'positionMs': 42000} : null,
      playingStream: playing.stream,
      write: (_) async {
        attempts++;
        if (attempts == 1) throw StateError('disk busy');
      },
    );
    await persistence.save();
    expect(attempts, 0);
    ready = true;
    await persistence.save();
    await persistence.save();
    expect(attempts, 2);
    await persistence.dispose();
    await playing.close();
  });

  test('saves periodically, on pause and on lifecycle changes', () async {
    final playing = StreamController<bool>(sync: true);
    var captures = 0;
    final persistence = PlaybackStatePersistence(
      snapshot: () {
        captures++;
        return null;
      },
      playingStream: playing.stream,
    );
    playing.add(true);
    await Future<void>.delayed(const Duration(milliseconds: 2100));
    expect(captures, 1);
    playing.add(false);
    expect(captures, 2);
    await Future<void>.delayed(const Duration(milliseconds: 2100));
    expect(captures, 2);
    persistence.didChangeAppLifecycleState(AppLifecycleState.paused);
    persistence.didChangeAppLifecycleState(AppLifecycleState.detached);
    expect(captures, 4);
    await persistence.dispose();
    await playing.close();
  });
}
