import 'support/v2_fixture.dart';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'bound media preserves imported identity and original provider lyrics',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensure({});
      await bridge.importPlugin(
        'import-source.js',
        v2Fixture(
          id: 'cc.baka.qq',
          capabilities: [
            'search',
            'entities.get',
            'media.prepare',
            'media.resolve',
            'lyrics.get',
          ],
          metadata: {
            'sourceId': 'qq.v1',
            'supportedQualities': ['320k'],
          },
          handlers: """search:async()=>({items:[],nextCursor:null}),
        entities:{get:async()=>({songmid:'IMPORTED_MID'})},
        media:{prepare:async({entity})=>({token:entity.token}),resolve:async()=>{throw Error('source unavailable')}},
        lyrics:{get:async({entity:t})=>{if(t.id!==42||t.token!=='preserved')throw Error('lost imported identity');return {rawLrc:t.songmid?'[00:01.00]imported lyrics':''};}}""",
        ),
      );
      final originalPlatform = bridge.platforms.single;
      final imported = Track.fromJson({
        'id': 42,
        'title': 'Song',
        'artist': 'Singer',
        'token': 'preserved',
      }, providerId: originalPlatform);
      final originalLyrics = await bridge.getLyric(imported);
      expect(originalLyrics.rawLrc, contains('imported lyrics'));
      expect(originalLyrics.parsedLines, isNotEmpty);
      expect(imported.raw.containsKey('songmid'), isFalse);

      await bridge.importPlugin('resolver.js', """// @baka-provider 2
module.exports={manifest:{apiVersion:2,id:'fixture.resolver',kind:'resolver',sources:['qq.v1'],name:'Resolver',author:'Tests',version:'1.0.0',capabilities:['media.resolve']},handlers:{media:{resolve:async({entity,context})=>{if(entity.id!==42||context.token!=='preserved')throw Error('lost owner');return {url:'https://example.test/audio'};}}}};
""");
      await bridge.bindResolver(originalPlatform, 'fixture.resolver');
      final media = await QualityResolver(bridge).resolveDetailed(imported);
      expect(media.requestedTrack, same(imported));
      expect(media.resolvedTrack.providerId, originalPlatform);
      expect(media.resolvedTrack.id, 42);
      final lyrics = await bridge.getLyric(media.resolvedTrack);
      expect(lyrics.rawLrc, contains('imported lyrics'));
      expect(lyrics.parsedLines, isNotEmpty);
    },
  );
}
