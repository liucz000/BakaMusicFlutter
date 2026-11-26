import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

PluginCatalogItem provider(
  String id, {
  String? providerId,
  String displayName = 'Renamed Music',
  List<Object?> aliases = const [],
  int apiVersion = 2,
  String? platform,
  String kind = 'native',
}) => PluginCatalogItem(
  id: id,
  platform: platform ?? providerId ?? id,
  providerId: providerId ?? id,
  displayName: displayName,
  apiVersion: apiVersion,
  version: '2.0.0',
  srcUrl: '',
  kind: kind,
  manifest: {'legacyPlatforms': aliases},
);

Track song(String platform) =>
    Track(platform: platform, id: 42, title: 'Saved song');

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RustBridge bridge;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    bridge = await RustBridge.ensure({});
  });
  setUp(() => bridge.pluginCatalog = []);
  tearDown(() => bridge.pluginCatalog = []);

  test(
    'saved V1 platform and renamed V2 display names select the active provider',
    () {
      final plugin = provider(
        'installed',
        providerId: 'org.lyramesh.qq.l1',
        displayName: 'New title',
        aliases: ['QQ音乐[T]'],
      );
      bridge.pluginCatalog = [plugin];
      for (final name in [
        'installed',
        'org.lyramesh.qq.l1',
        'New title',
        'QQ音乐[T]',
      ]) {
        expect(bridge.pluginFor(name), same(plugin), reason: name);
      }
      expect(bridge.pluginFor('QQ音乐[H]'), isNull);
      expect(bridge.pluginFor('qq'), isNull);
    },
  );

  test(
    'exact installation ID wins over an earlier conflicting alias or platform',
    () {
      final conflict = provider(
        'other',
        platform: 'target',
        aliases: ['target'],
      );
      final exact = provider('target', providerId: 'org.example.target');
      for (final catalog in [
        [conflict, exact],
        [exact, conflict],
      ]) {
        bridge.pluginCatalog = catalog;
        expect(bridge.pluginFor('target'), same(exact));
      }
    },
  );

  test('ambiguous display, legacy and canonical platform matches never pick catalog order', () {
    final first = provider(
      'one',
      displayName: 'Shared',
      aliases: ['Old'],
      providerId: 'org.example.shared',
    );
    final second = provider(
      'two',
      displayName: 'Shared',
      aliases: ['Old'],
      providerId: 'org.example.shared',
    );
    for (final catalog in [
      [first, second],
      [second, first],
    ]) {
      bridge.pluginCatalog = catalog;
      for (final name in ['Shared', 'Old', 'org.example.shared']) {
        expect(bridge.pluginFor(name), isNull, reason: name);
      }
    }
  });

  test('canonical names cannot hide another providers explicit alias', () {
    bridge.pluginCatalog = [
      provider('one', platform: 'QQ音乐', apiVersion: 1),
      provider('two', aliases: ['QQ音乐']),
    ];
    expect(bridge.pluginFor('QQ音乐'), isNull);
    expect(bridge.lxSourceFor(song('QQ音乐')), isNull);
  });

  test(
    'aliases remain exact and malformed metadata does not create aliases',
    () {
      bridge.pluginCatalog = [
        provider('one', aliases: ['Old', '', ' ', 7, null]),
      ];
      expect(bridge.pluginFor('Old')?.id, 'one');
      for (final name in ['', ' ', 'old', ' Old ', '7']) {
        expect(bridge.pluginFor(name), isNull, reason: name);
      }
      final malformed = PluginCatalogItem.fromJson({
        'id': 'broken',
        'platform': 'org.example.broken',
        'apiVersion': 2,
        'version': '2.0.0',
        'manifest': {'legacyPlatforms': 'Old'},
      });
      expect(malformed.legacyPlatforms, isEmpty);
    },
  );

  test('legacy manifests cannot opt into V2 alias or display-name routing', () {
    final legacy = provider(
      'old',
      platform: 'Original',
      apiVersion: 1,
      displayName: 'Pretend',
      aliases: ['Alias'],
    );
    bridge.pluginCatalog = [legacy];
    expect(bridge.pluginFor('Original'), same(legacy));
    expect(bridge.pluginFor('Alias'), isNull);
    expect(bridge.pluginFor('Pretend'), isNull);
  });

  test('deactivation removes alias routing and reactivation restores it', () {
    final plugin = provider('installed', aliases: ['Old']);
    bridge.pluginCatalog = [plugin];
    expect(bridge.pluginFor('Old'), same(plugin));
    bridge.pluginCatalog = [];
    expect(bridge.pluginFor('Old'), isNull);
    bridge.pluginCatalog = [plugin];
    expect(bridge.pluginFor('Old'), same(plugin));
  });

  test('catalog snapshots retain valid aliases across round trips', () {
    final original = provider('installed', aliases: ['QQ音乐[T]', 'QQ音乐[T]', 7]);
    final restored = PluginCatalogItem.fromJson(original.toJson());
    expect(restored.legacyPlatforms, ['QQ音乐[T]']);
    bridge.pluginCatalog = [restored];
    expect(bridge.pluginFor('QQ音乐[T]'), same(restored));
  });

  test(
    'stable Lyra provider IDs keep LX mapping after arbitrary display renames',
    () {
      for (final entry in {
        'org.lyramesh.qq.l1': 'tx',
        'org.lyramesh.qq.l2': 'tx',
        'org.lyramesh.wy': 'wy',
        'org.lyramesh.kg': 'kg',
        'org.lyramesh.kw': 'kw',
      }.entries) {
        final plugin = provider(
          'installed',
          providerId: entry.key,
          displayName: 'Renamed',
        );
        bridge.pluginCatalog = [plugin];
        expect(bridge.lxSourceFor(song('installed')), entry.value);
        expect(bridge.lxSourceFor(song(entry.key)), entry.value);
        expect(bridge.lxSourceFor(song('Renamed')), entry.value);
      }
    },
  );

  test(
    'LX supports explicit legacy tier names without broad substring matching',
    () {
      bridge.pluginCatalog = [];
      for (final entry in {
        'QQ音乐': 'tx',
        'QQ音乐[T]': 'tx',
        'QQ音乐[H]': 'tx',
        '网易云音乐[T]': 'wy',
        '酷狗音乐[T]': 'kg',
        '酷我音乐[T]': 'kw',
        '咪咕音乐': 'mg',
      }.entries) {
        expect(bridge.lxSourceFor(song(entry.key)), entry.value);
      }
      for (final name in [
        'qq',
        'QQ音乐[untrusted]',
        'org.lyramesh.qq.l1',
        '汽水音乐',
        'JOOX',
      ]) {
        expect(bridge.lxSourceFor(song(name)), isNull, reason: name);
      }
    },
  );

  test(
    'ambiguous or conflicting LX alias families cannot redirect playback',
    () {
      bridge.pluginCatalog = [
        provider('one', aliases: ['QQ音乐[T]']),
        provider('two', aliases: ['QQ音乐[T]']),
      ];
      expect(bridge.lxSourceFor(song('QQ音乐[T]')), isNull);
      bridge.pluginCatalog = [
        provider('one', displayName: 'QQ音乐', aliases: ['酷狗音乐']),
      ];
      expect(bridge.lxSourceFor(song('one')), isNull);
      bridge.pluginCatalog = [provider('lx', displayName: 'QQ音乐', kind: 'lx')];
      expect(bridge.lxSourceFor(song('lx')), isNull);
    },
  );
  test(
    'saved old platform reaches real V2 media and entity handlers through FFI',
    () async {
      await bridge.importPlugin('legacy-alias-routing.js', r"""
// @baka-provider 2
module.exports = {
  manifest: {
    apiVersion: 2, id: 'org.example.alias-routing', name: 'Renamed Provider',
    version: '2.0.0', legacyPlatforms: ['Saved Provider[T]'],
    capabilities: ['entities.get', 'media.resolve']
  },
  handlers: {
    entities: {get: async ({entity}) => ({...entity, artwork: 'https://example.test/restored-cover'})},
    media: {resolve: async ({entity,quality}) => {
      if (entity.id !== 42) throw new Error('identity changed');
      return {url: 'https://example.test/alias/' + quality, quality};
    }}
  }
};
""");
      final plugin = bridge.pluginCatalog.single;
      addTearDown(() => bridge.removePlugin(plugin.id));
      final track = song('Saved Provider[T]');
      expect(bridge.pluginFor(track.platform)?.id, plugin.id);
      expect(
        (await bridge.getMusicInfo(track)).artwork,
        'https://example.test/restored-cover',
      );
      final source = await bridge.getMediaSource(track, quality: '320k');
      expect(source.url, 'https://example.test/alias/320k');
      final direct = await bridge.callProviderCapability(
        'Renamed Provider',
        'media.resolve',
        {
          'entity': {'id': 42},
          'quality': '128k',
        },
      ) as Map;
      expect(direct['url'], 'https://example.test/alias/128k');
    },
  );
}
