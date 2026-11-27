import 'support/v2_fixture.dart';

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
      await bridge.importPlugin(
        'playback-test.js',
        v2Fixture(
          id: 'fixture.playbacktest',
          capabilities: ['entities.get', 'media.resolve', 'auth.status'],
          metadata: {
            'supportedQualities': ['master', 'flac', '128k'],
          },
          prelude: 'let count=0;',
          handlers: """entities:{get:async({entity})=>({...entity,privateToken:'secret'})},
        media:{resolve:async({entity:t,quality:q})=>{
          count++;if(t.privateToken!=='secret'||typeof t.id!=='number')throw Error('lost metadata');
          if(t.id===2)await new Promise(r=>setTimeout(r,350));
          if(q==='master')return null;
          return {url:'https://example.test/'+t.id+'/'+q,headers:{Referer:'https://example.test'}};
        }},auth:{status:async()=>count}""",
        ),
      );
      final track = Track(
        providerId: 'fixture.playbacktest',
        id: 1,
        title: 'Song',
      );
      final resolver = QualityResolver(bridge);
      final first = await resolver.resolveDetailed(track);
      expect(first.quality, 'flac');
      expect(first.resolvedTrack.raw['privateToken'], 'secret');
      expect(first.source.headers['Referer'], 'https://example.test');
      expect(first.diagnostics['cacheHit'], false);
      final second = await resolver.resolveDetailed(track);
      expect(second.diagnostics['cacheHit'], true);
      expect(await bridge.callEntry(track.providerId, 'auth.status', [{}]), 5);
      await resolver.resolveDetailed(track, fresh: true);
      expect(await bridge.callEntry(track.providerId, 'auth.status', [{}]), 10);

      final oldToken = bridge.beginPlaybackRequest();
      final slow = resolver.resolveDetailed(
        Track(providerId: track.providerId, id: 2, title: 'Slow'),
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
    'unavailable provider cannot search or play an unrelated provider',
    () async {
      final bridge = RustBridge.instance;
      await bridge.importPlugin(
        'unavailable.js',
        v2Fixture(
          id: 'fixture.unavailable',
          capabilities: ['media.resolve'],
          metadata: {
            'supportedQualities': ['128k'],
          },
          handlers: 'media:{resolve:async()=>null}',
        ),
      );
      await bridge.importPlugin(
        'other.js',
        v2Fixture(
          id: 'fixture.other',
          capabilities: ['search', 'media.resolve'],
          metadata: {
            'supportedQualities': ['128k'],
          },
          handlers: """search:async()=>{throw Error('unrelated search ran')},media:{resolve:async()=>{throw Error('unrelated source ran')}}""",
        ),
      );
      final original = Track(
        providerId: 'fixture.unavailable',
        id: 77,
        title: 'Song',
        durationMs: 240000,
      );
      await expectLater(
        QualityResolver(
          bridge,
          preferredQuality: '128k',
        ).resolveDetailed(original),
        throwsA(isA<RustBridgeException>()),
      );
      expect(original.providerId, 'fixture.unavailable');
      expect(original.id, 77);
    },
  );
}
