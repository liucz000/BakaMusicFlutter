import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'both presentation entries preserve partial source metadata in Rust',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensure({
        'fixture': r'''
        module.exports = {
          platform: 'Enrichment', supportedQualities: ['flac'],
          getMusicInfo: async () => ({id: 'wrong', platform: 'wrong',
            title: 'Updated', token: null,
            qualitys: {flac: {size: 42, hash: null}},
            source: {flac: {size: 84, url: null}}}),
          getMediaSource: async t => {
            if (t.id !== 42 || t.platform !== 'Enrichment' || t.token !== 'keep'
                || t.qualities.flac.hash !== 'HASH'
                || t.source.flac.url !== 'https://example.test/original') {
              throw Error('source metadata erased');
            }
            return {url: 'https://example.test/audio.flac'};
          }
        };
      ''',
      });
      final original = Track.fromJson({
        'id': 42,
        'platform': 'Enrichment',
        'title': 'Original',
        'token': 'keep',
        'qualities': {
          'flac': {'hash': 'HASH'},
        },
        'source': {
          'flac': {'url': 'https://example.test/original'},
        },
      }, platform: 'Enrichment');
      for (final token in [null, bridge.beginPlaybackRequest()]) {
        final track = await bridge.getMusicInfo(original, playbackToken: token);
        expect(track.id, 42);
        expect(track.title, 'Updated');
        expect(track.raw['platform'], 'Enrichment');
        expect(track.raw['token'], 'keep');
        expect(track.raw['qualities']['flac'], {'hash': 'HASH', 'size': 42});
        expect(track.raw['source']['flac'], {
          'url': 'https://example.test/original',
          'size': 84,
        });
        expect(
          (await bridge.getMediaSource(track, quality: 'flac')).url,
          'https://example.test/audio.flac',
        );
      }
      expect(original.title, 'Original');
      expect(original.raw['qualities']['flac'], {'hash': 'HASH'});
      // Generic plugin calls still expose the provider's original response.
      final raw = await bridge.callEntry('Enrichment', 'getMusicInfo', [
        original.toPluginJson(),
      ]) as Map;
      expect(raw['id'], 'wrong');
      expect(raw['token'], isNull);
    },
  );
}
