import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/quality_resolver.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await RustBridge.ensure({});
  });
  test(
    'native resolution preserves quality, metadata, caching and cancellation',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensure({});
      await bridge.importPlugin('playback-test.js', '''
let count = 0;
module.exports = {
  platform: 'Playback Test', supportedQualities: ['master','flac','128k'],
  search: async () => ({data: [], isEnd: true}),
  getMusicInfo: async t => ({...t, privateToken: 'secret'}),
  getMediaSource: async (t,q) => {
    count++;
    if (t.privateToken !== 'secret' || typeof t.id !== 'number') throw Error('lost metadata');
    if (t.id === 2) await new Promise(r => setTimeout(r, 350));
    if (q === 'master') return null;
    return {url:'https://example.test/' + t.id + '/' + q, headers:{Referer:'https://example.test'}};
  },
  count: async () => count
};
''');
      final track = Track(platform: 'Playback Test', id: 1, title: 'Song');
      final resolver = QualityResolver(bridge);
      final first = await resolver.resolveDetailed(track);
      expect(first.quality, 'flac');
      expect(first.resolvedTrack.raw['privateToken'], 'secret');
      expect(first.source.headers['Referer'], 'https://example.test');
      expect(first.diagnostics['cacheHit'], false);
      final second = await resolver.resolveDetailed(track);
      expect(second.diagnostics['cacheHit'], true);
      expect(await bridge.callEntry(track.platform, 'count', []), 5);
      await resolver.resolveDetailed(track, fresh: true);
      expect(await bridge.callEntry(track.platform, 'count', []), 10);

      final oldToken = bridge.beginPlaybackRequest();
      final slow = resolver.resolveDetailed(
        Track(platform: track.platform, id: 2, title: 'Slow'),
        token: oldToken,
      );
      final cancelled = expectLater(slow, throwsA(isA<RustBridgeException>()));
      await Future<void>.delayed(const Duration(milliseconds: 80));
      final newToken = bridge.beginPlaybackRequest();
      final current = await resolver.resolveDetailed(track, token: newToken);
      await cancelled;
      expect(current.source.url, contains('/1/flac'));
      await expectLater(
        resolver.resolveDetailed(track, token: oldToken),
        throwsA(isA<RustBridgeException>()),
      );
    },
  );

  test(
    'native fallback filters duration and preserves original identity',
    () async {
      final bridge = RustBridge.instance;
      await bridge.importPlugin('fallback-first.js', '''
module.exports={platform:'Unavailable',supportedQualities:['128k'],search:async()=>({data:[]}),getMediaSource:async()=>null};
''');
      await bridge.importPlugin('fallback-second.js', '''
module.exports={platform:'Fallback',supportedQualities:['128k'],
search:async()=>({data:[{id:'wrong',title:'Song',duration:500},{id:'right',title:'Song',duration:245}]}),
getMediaSource:async(t)=>({url:'https://example.test/'+t.id})};
''');
      final original = Track(
        platform: 'Unavailable',
        id: 77,
        title: 'Song',
        durationMs: 240000,
      );
      final resolved = await QualityResolver(
        bridge,
        preferredQuality: '128k',
      ).resolveDetailed(original);
      expect(resolved.requestedTrack.id, 77);
      expect(resolved.resolvedTrack.id, 'right');
      expect(resolved.resolvedTrack.platform, 'Fallback');
    },
  );
}
