import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'imported metadata and fallback source both produce native lyrics',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensure({});
      await bridge.importPlugin('import-source.js', '''
module.exports = {
  platform: 'Import Source', supportedQualities: ['320k'],
  search: async () => ({isEnd:true,data:[]}),
  getMusicInfo: async t => ({songmid: 'IMPORTED_MID'}),
  getMediaSource: async t => {throw Error('source unavailable')},
  getLyric: async t => {
    if (t.id !== 42 || t.token !== 'preserved') throw Error('lost imported identity');
    if (!t.songmid) return {rawLrc: ''};
    return {rawLrc: '[00:01.00]imported lyrics'};
  }
};
''');
      final originalPlatform = bridge.platforms.single;
      final imported = Track.fromJson({
        'id': 42,
        'title': 'Song',
        'artist': 'Singer',
        'token': 'preserved',
      }, platform: originalPlatform);
      final originalLyrics = await bridge.getLyric(imported);
      expect(originalLyrics.rawLrc, contains('imported lyrics'));
      expect(originalLyrics.parsedLines, isNotEmpty);
      expect(imported.raw.containsKey('songmid'), isFalse);

      await bridge.importPlugin('fallback-source.js', '''
module.exports = {
  platform: 'Fallback Source', supportedQualities: ['320k'],
  search: async () => ({isEnd:true,data:[{id:'0042',title:'Song',artist:'Singer',hash:'HASH'}]}),
  getMediaSource: async t => ({url:'https://example.test/audio'}),
  getLyric: async t => {
    if (t.id !== '0042' || t.hash !== 'HASH') throw Error('wrong fallback identity');
    return {rawLrc:'[00:01.00]fallback lyrics'};
  }
};
''');
      final media = await QualityResolver(bridge).resolveDetailed(imported);
      expect(media.requestedTrack, same(imported));
      expect(media.resolvedTrack.platform, isNot(originalPlatform));
      expect(media.resolvedTrack.id, '0042');
      final fallbackLyrics = await bridge.getLyric(media.resolvedTrack);
      expect(fallbackLyrics.rawLrc, contains('fallback lyrics'));
      expect(fallbackLyrics.parsedLines, isNotEmpty);
    },
  );
}
