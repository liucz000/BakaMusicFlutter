import 'support/v2_fixture.dart';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('native blank rows preserve interludes and timed word ends', () async {
    SharedPreferences.setMockInitialValues({});
    final bridge = await RustBridge.ensure({});
    await bridge.importPlugin(
      'blank-rows-fixture.js',
      v2Fixture(
        id: 'fixture.blankrows',
        capabilities: ['lyrics.get'],
        handlers: 'lyrics:{get:async ({entity})=>({rawLrc:entity.lyric})}',
      ),
    );
    final platform = bridge.pluginCatalog.single.id;
    addTearDown(() => bridge.removePlugin(platform));
    const raw =
        '[00:00.00]\n[00:01.00]first\n[00:02.00]\n'
        '[00:03.00]\n[00:06.00]next\n[00:07.00]';
    final track = Track(
      providerId: platform,
      id: 42,
      title: 'Song',
      raw: {'lyric': raw},
    );
    final result = await bridge.getLyric(track);
    final lines = result.parsedLines!;
    expect(lines.map((line) => line.text), ['first', 'next']);
    expect(lines.map((line) => line.startTime), [
      const Duration(seconds: 1),
      const Duration(seconds: 6),
    ]);
    expect(lines.map((line) => line.lineDuration), [
      const Duration(seconds: 1),
      const Duration(seconds: 1),
    ]);
    expect(track.raw['lyric'], raw);

    final timed = await bridge.getLyric(
      Track(
        providerId: platform,
        id: 43,
        title: 'Timed',
        raw: {'lyric': '[1000,5000]<0,5000,0>word\n[00:02.00]\n[00:08.00]next'},
      ),
    );
    expect(timed.parsedLines!.first.text, 'word');
    expect(timed.parsedLines!.first.lineDuration, const Duration(seconds: 5));
    expect(
      timed.parsedLines!.first.words!.single.duration,
      const Duration(seconds: 5),
    );
  });
}
