import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'LX overrides playback capabilities, not lyrics or ordinary APIs',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensure({});
      await bridge.importPlugin('native-routing.js', r"""
let lyrics = 0;
module.exports = {
  platform: 'QQ音乐', supportedQualities: ['128k'],
  search: async () => ({data: [{id: 42, title: 'Song'}], isEnd: true}),
  getMusicInfo: async t => ({...t, artwork: 'https://example.test/cover', qualities: {'128k': {size: 1024}}}),
  getLyric: async t => {
    lyrics++;
    if (typeof t.id !== 'number') throw Error('identity changed');
    return {rawLrc: '[00:01.00]original lyrics'};
  },
  getMediaSource: async () => ({url: 'https://example.test/native'}),
  lyricCalls: () => lyrics
};
""");
      await bridge.importPlugin('lx-routing.js', r"""
/* @name LX Routing Fixture */
lx.on(lx.EVENT_NAMES.request, async ({source, action, info}) => {
  if (source !== 'tx' || action !== 'musicUrl') throw Error('wrong route');
  if (!info.musicInfo._types.master) throw Error('master metadata missing');
  await new Promise(r => setTimeout(r, 400));
  return 'https://example.test/lx/' + info.type;
});
lx.send(lx.EVENT_NAMES.inited, {sources: {tx: {actions: ['musicUrl'], qualitys: ['128k', 'master']}}});
""");
      final lxId = bridge.installedPlugins.singleWhere(
        (p) => p['kind'] == 'lx',
      )['platform']!;
      await bridge.setPluginEnabled(lxId, true);
      final track = Track(
        platform: 'QQ音乐',
        id: 42,
        title: 'Song',
        raw: {
          'id': 42,
          'qualities': {
            '128k': {'size': 1024},
          },
        },
      );
      expect(bridge.qualitiesFor(track), ['128k']);
      final (_, choices) = await bridge.qualityChoicesFor(track);
      expect(choices.map((c) => c.value), ['128k']);
      expect(choices.first.sizeText, '1.00 KB');
      expect(
        (await bridge.getMusicInfo(track)).artwork,
        'https://example.test/cover',
      );
      expect((await bridge.search('QQ音乐', 'Song', 1)).$1.single.id, 42);

      var finished = false;
      final playback = bridge
          .resolvePlayback(track, preferred: 'master', fallback: false)
          .then((v) {
            finished = true;
            return v;
          });
      final first = bridge.getLyric(track);
      // The permission-checking async facade returns separate Futures. Assert
      // shared work/results (lyricCalls below), not Future object identity.
      final duplicate = bridge.getLyric(track);
      expect((await first).rawLrc, contains('original lyrics'));
      expect((await duplicate).rawLrc, contains('original lyrics'));
      expect(finished, isFalse);
      final result = await playback;
      expect(result['quality'], 'master');
      expect(result['requestedQuality'], 'master');
      expect(result['providerKind'], 'lx');
      expect((result['source'] as Map)['url'], endsWith('/lx/master'));
      expect(result['platform'], 'QQ音乐');
      expect(await bridge.callEntry('QQ音乐', 'lyricCalls', []), 1);

      await bridge.setPluginEnabled(lxId, false);
      expect(bridge.qualitiesFor(track), ['128k']);
      final (_, restored) = await bridge.qualityChoicesFor(track);
      expect(restored.map((c) => c.value), ['128k']);
      expect((await bridge.getMediaSource(track)).url, endsWith('/native'));
    },
  );

  test('LX does not override unofficial ordinary platform names', () async {
    final bridge = RustBridge.instance;
    await bridge.importPlugin('unofficial-native.js', r"""
module.exports = {
  platform: 'qq', supportedQualities: ['128k', 'master'],
  getMediaSource: async () => ({url: 'https://example.test/unofficial'})
};
""");
    await bridge.importPlugin('lx-unofficial.js', r"""
/* @name LX Unofficial Fixture */
lx.on(lx.EVENT_NAMES.request, async () => 'https://example.test/lx/hijack');
lx.send(lx.EVENT_NAMES.inited, {sources: {tx: {actions: ['musicUrl'], qualitys: ['128k', 'master']}}});
""");
    final lxId = bridge.installedPlugins.lastWhere(
      (p) => p['kind'] == 'lx',
    )['platform']!;
    await bridge.setPluginEnabled(lxId, true);
    final track = Track(platform: 'qq', id: 1, title: 'Song');
    expect(bridge.lxSourceFor(track), isNull);
    expect(bridge.qualitiesFor(track), ['128k', 'master']);
    expect(
      (await bridge.getMediaSource(track, quality: 'master')).url,
      endsWith('/unofficial'),
    );
    expect(
      (await bridge.resolvePlayback(
            track,
            preferred: 'master',
            fallback: false,
          ))['source']
          as Map,
      containsPair('url', 'https://example.test/unofficial'),
    );
  });

  test('ordinary pending URL does not block lyric or metadata calls', () async {
    final bridge = RustBridge.instance;
    await bridge.importPlugin('parallel-routing.js', r"""
module.exports = {
  platform: 'Parallel', supportedQualities: ['128k'],
  getMediaSource: async () => { await new Promise(r => setTimeout(r, 600)); return {url: 'https://example.test/parallel'}; },
  getMusicInfo: async t => ({...t, artwork: 'https://example.test/art'}),
  getLyric: async () => ({rawLrc: '[00:01.00]parallel'})
};
""");
    final track = Track(platform: 'Parallel', id: 1, title: 'Parallel');
    var finished = false;
    final source = bridge
        .resolvePlayback(track, preferred: '128k', fallback: false)
        .then((v) {
          finished = true;
          return v;
        });
    await Future<void>.delayed(const Duration(milliseconds: 50));
    await Future.wait([
      bridge
          .getLyric(track)
          .then((v) => expect(v.rawLrc, contains('parallel'))),
      bridge
          .getMusicInfo(track)
          .then((v) => expect(v.artwork, endsWith('/art'))),
    ]);
    expect(finished, isFalse);
    await source;
  });
}
