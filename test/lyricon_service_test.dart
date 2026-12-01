import 'dart:async';
import 'dart:convert';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/lyricon_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late List<MethodCall> calls;
  late List<(Track, int, Completer<LyricText>)> loads;
  late List<Object> errors;
  late LyriconPublisher publisher;
  var failNext = false;

  Track track(
    Object id, {
    String provider = 'fixture',
    String title = 'Song',
  }) => Track(providerId: provider, id: id, title: title, artists: ['Artist']);

  LyriconSnapshot sample(
    Track? current, {
    bool matching = true,
    int token = 1,
    int revision = 0,
    int position = 1000,
    int offset = 0,
    bool ready = true,
    bool playing = true,
    double speed = 1,
  }) => LyriconSnapshot(
    track: current,
    installedTrack: matching ? current : null,
    playbackToken: token,
    sourceRevision: revision,
    position: Duration(milliseconds: position),
    duration: const Duration(seconds: 180),
    offsetMs: offset,
    ready: ready,
    playing: playing,
    speed: speed,
  );

  Future<void> flush() async {
    await Future<void>.delayed(Duration.zero);
    await publisher.idle;
  }

  List<MethodCall> method(String name) =>
      calls.where((call) => call.method == name).toList();

  setUp(() {
    calls = [];
    loads = [];
    errors = [];
    failNext = false;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(LyriconService.channel, (call) async {
          if (failNext) {
            failNext = false;
            throw PlatformException(code: 'temporarily_unavailable');
          }
          calls.add(call);
          return null;
        });
    publisher = LyriconPublisher(
      send: (method, args) =>
          LyriconService.channel.invokeMethod<void>(method, args),
      load: (selected, token) {
        final result = Completer<LyricText>();
        loads.add((selected, token, result));
        return result.future;
      },
      onError: errors.add,
      retryDelay: Duration.zero,
    );
  });

  tearDown(() async {
    await publisher.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(LyriconService.channel, null);
  });

  test(
    'forwards native rich lyrics without reinterpretation in both workspaces',
    () async {
      const lines = <Map<String, dynamic>>[
        {
          'begin': 1000,
          'end': 2200,
          'text': 'Hello',
          'translation': '你好',
          'roma': 'hello',
          'isAlignedRight': true,
          'words': [
            {'begin': 1000, 'end': 2200, 'text': 'Hello'},
          ],
          'secondary': 'oh',
          'secondaryWords': [
            {'begin': 1500, 'end': 2000, 'text': 'oh'},
          ],
        },
      ];
      for (final provider in ['fixture', Track.localProviderId]) {
        publisher.update(sample(track('one', provider: provider)));
        await flush();
        expect((method('setSong').last.arguments as Map)['lyrics'], isEmpty);
        loads.last.$3.complete(
          const LyricText(rawLrc: '', lyriconLines: lines),
        );
        await flush();
        final song = method('setSong').last.arguments as Map;
        expect(song['lyrics'], lines);
        expect(jsonDecode(song['id'] as String), ['baka', provider, 'one']);
        expect(song['name'], 'Song');
        expect(song['artist'], 'Artist');
        expect(song['duration'], 180000);
      }
      expect(errors, isEmpty);
    },
  );

  test(
    'late lyrics cannot cross track, token or selected-source changes',
    () async {
      final a = track(1), b = track('1');
      publisher.update(sample(a));
      publisher.update(sample(b));
      publisher.update(sample(b, token: 2));
      publisher.update(sample(b, token: 2, revision: 1));
      expect(loads.length, 4);
      for (var i = 0; i < loads.length; i++) {
        loads[i].$3.complete(
          LyricText(
            rawLrc: '',
            lyriconLines: [
              {'begin': 0, 'end': 1000, 'text': 'revision $i'},
            ],
          ),
        );
      }
      await flush();
      final songs = method('setSong').map((call) => call.arguments as Map);
      expect(songs.last['lyrics'], [
        {'begin': 0, 'end': 1000, 'text': 'revision 3'},
      ]);
      expect(jsonEncode(songs.toList()), isNot(contains('revision 0')));
      expect(jsonEncode(songs.toList()), isNot(contains('revision 1')));
      expect(jsonEncode(songs.toList()), isNot(contains('revision 2')));
    },
  );

  test(
    'metadata updates retain loaded words and do not reload or resend per tick',
    () async {
      publisher.update(sample(track(1)));
      loads.single.$3.complete(
        const LyricText(
          rawLrc: '',
          lyriconLines: [
            {'begin': 0, 'end': 2000, 'text': 'retained'},
          ],
        ),
      );
      await flush();
      publisher.update(sample(track(1, title: 'Enriched')));
      await flush();
      expect((method('setSong').last.arguments as Map)['name'], 'Enriched');
      expect((method('setSong').last.arguments as Map)['lyrics'], isNotEmpty);
      final count = method('setSong').length;
      for (var i = 0; i < 20; i++) {
        publisher.update(
          sample(track(1, title: 'Enriched'), position: 2000 + i),
        );
      }
      await flush();
      expect(method('setSong').length, count);
      expect(loads.length, 1);
    },
  );

  test(
    'state reflects ready, pause, speed, seek and native signed offsets',
    () async {
      final current = track(1);
      publisher.update(sample(current, ready: false));
      await flush();
      expect((method('setState').last.arguments as Map)['playing'], false);
      publisher.update(
        sample(current, position: 4000, offset: 350, speed: 1.5),
        discontinuity: true,
      );
      await flush();
      expect(method('setState').last.arguments, {
        'position': 4350,
        'playing': true,
        'speed': 1.5,
        'discontinuity': true,
      });
      publisher.update(
        sample(current, position: 100, offset: -350, playing: false),
        discontinuity: true,
      );
      await flush();
      expect((method('setState').last.arguments as Map)['position'], -250);
      expect((method('setState').last.arguments as Map)['playing'], false);
    },
  );

  test(
    'uninstalled or cleared playback removes old lyrics and retires loads',
    () async {
      publisher.update(sample(track(1)));
      await flush();
      publisher.update(sample(track(2), matching: false));
      loads.single.$3.complete(
        const LyricText(
          rawLrc: '',
          lyriconLines: [
            {'text': 'stale'},
          ],
        ),
      );
      await flush();
      expect(method('setSong').last.arguments, isNull);
      expect((method('setState').last.arguments as Map)['playing'], false);
      publisher.update(sample(null));
      await flush();
      expect(method('setSong').last.arguments, isNull);
    },
  );

  test(
    'platform failure is isolated and next sample replays loaded song',
    () async {
      publisher.update(sample(track(1)));
      loads.single.$3.complete(
        const LyricText(
          rawLrc: '',
          lyriconLines: [
            {'begin': 0, 'end': 2000, 'text': 'current'},
          ],
        ),
      );
      await flush();
      failNext = true;
      publisher.update(sample(track(1), position: 1200));
      await flush();
      expect(errors, hasLength(1));
      final count = method('setSong').length;
      publisher.update(sample(track(1), position: 1200));
      await flush();
      expect(method('setSong').length, count + 1);
      expect((method('setSong').last.arguments as Map)['lyrics'], isNotEmpty);
      expect(loads.length, 1);
    },
  );

  test('transient lyric failures retry and successful retry publishes current words', () async {
    publisher.update(sample(track(1)));
    loads.single.$3.completeError(StateError('temporarily unavailable'));
    await flush();
    await flush();
    expect(loads, hasLength(2));
    loads.last.$3.complete(
      const LyricText(
        rawLrc: '',
        lyriconLines: [
          {'begin': 0, 'end': 2000, 'text': 'recovered'},
        ],
      ),
    );
    await flush();
    expect((method('setSong').last.arguments as Map)['lyrics'], [
      {'begin': 0, 'end': 2000, 'text': 'recovered'},
    ]);
  });

  test(
    'failed lyric retries are bounded and retired on source changes',
    () async {
      publisher.update(sample(track(1)));
      for (var i = 0; i < 4; i++) {
        loads.last.$3.completeError(StateError('offline'));
        await flush();
        await flush();
      }
      expect(loads, hasLength(4));
      publisher.update(sample(track(2)));
      expect(loads, hasLength(5));
      loads.last.$3.completeError(StateError('retired'));
      publisher.update(sample(null));
      await flush();
      await flush();
      expect(loads, hasLength(5));
      expect(method('setSong').last.arguments, isNull);
    },
  );

  test(
    'disposal prevents pending lyric completion or later samples publishing',
    () async {
      publisher.update(sample(track(1)));
      await flush();
      await publisher.dispose();
      final count = calls.length;
      loads.single.$3.complete(
        const LyricText(
          rawLrc: '',
          lyriconLines: [
            {'text': 'retired'},
          ],
        ),
      );
      publisher.update(sample(track(2)));
      await flush();
      expect(calls.length, count);
      expect(calls.last.method, 'dispose');
    },
  );
}
