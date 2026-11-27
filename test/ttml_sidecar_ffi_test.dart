import 'support/v2_fixture.dart';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'native TTML sidecars retain duplicate-key ownership and timed roman words',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensure({});
      await bridge.importPlugin(
        'ttml-sidecar-fixture.js',
        v2Fixture(
          id: 'fixture.ttmlsidecar',
          capabilities: ['lyrics.get'],
          handlers: 'lyrics:{get:async ({entity})=>({rawLrc:entity.lyric,translation:entity.translation})}',
        ),
      );
      final platform = bridge.pluginCatalog.single.id;
      addTearDown(() => bridge.removePlugin(platform));
      const raw = '''<tt timing="Word"><head><metadata>
<translation><text for="duplicate">old</text><text for="duplicate">English first</text><text for="missing">ignored</text></translation>
<transliteration><text for="duplicate"><span begin="2s" end="2.5s">ai </span><span begin="2.5s" end="3s">yue</span></text></transliteration>
</metadata></head><body><div>
<p key="duplicate" begin="2s" end="3s"><span begin="2s" end="2.5s">爱</span><span begin="2.5s" end="3s">乐</span></p>
<p key="duplicate" begin="1s" end="2s">先行</p>
</div></body></tt>''';
      final track = Track(
        providerId: platform,
        id: 42,
        title: 'Song',
        raw: {'lyric': raw},
      );
      final result = await bridge.getLyric(track);
      final lines = result.parsedLines!;
      expect(lines.map((line) => line.text), ['先行', '爱乐']);
      expect(lines.first.translation, isNull);
      expect(lines.last.translation, 'English first');
      expect(lines.last.romanization, 'ai yue');
      expect(lines.last.words!.map((word) => word.romanWord), ['ai', 'yue']);
      expect(lines.last.words!.first.startTime, const Duration(seconds: 2));
      expect(
        lines.last.words!.first.duration,
        const Duration(milliseconds: 500),
      );
      expect(track.raw['lyric'], raw);
    },
  );
}
