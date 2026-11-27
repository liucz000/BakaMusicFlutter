import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';

Map<String, dynamic> _manifest() => {
  'apiVersion': 2,
  'kind': 'provider',
  'id': 'org.example.music',
  'name': 'Example Music',
  'author': 'Original author',
  'version': '2.1.0',
  'sourceId': 'example.v1',
  'capabilities': ['search', 'media.prepare', 'media.resolve'],
  'description': 'Complete metadata',
  'hints': {
    'links.resolve': ['Playlist URL'],
  },
  'supportedSearchType': ['music'],
  'userVariables': [
    {'key': 'token', 'name': 'Token'},
  ],
  'extension': {
    'nested': [1, 'two'],
  },
};
void main() {
  test(
    'malformed optional display fields preserve metadata without crashing UI',
    () {
      final manifest = {
        ..._manifest(),
        'description': 1,
        'hints': [],
        'supportedQualities': 'invalid',
        'supportedSearchType': {},
        'userVariables': false,
      };
      final plugin = PluginCatalogItem.fromJson({
        'id': 'org.example.music',
        'kind': 'provider',
        'manifest': manifest,
      });
      expect(plugin.description, '');
      expect(plugin.hints, isEmpty);
      expect(plugin.supportedQualities, isEmpty);
      expect(plugin.supportedSearchTypes, isEmpty);
      expect(plugin.userVariables, isEmpty);
      expect(plugin.manifest, manifest);
    },
  );
  test('strict catalog rejects legacy and inconsistent package identity', () {
    for (final input in <Map<String, dynamic>>[
      {
        'id': 'installed-legacy',
        'platform': 'Legacy Music',
        'version': '1.0.0',
      },
      {'id': 'installed-slot', 'kind': 'provider', 'manifest': _manifest()},
      {'id': 'org.example.music', 'kind': 'resolver', 'manifest': _manifest()},
      {
        'id': 'org.example.music',
        'kind': 'provider',
        'manifest': {..._manifest()}..remove('author'),
      },
    ]) {
      expect(() => PluginCatalogItem.fromJson(input), throwsA(anything));
    }
  });
  test('catalog round trip retains canonical owner and complete metadata', () {
    final manifest = _manifest();
    final plugin = PluginCatalogItem.fromJson({
      'id': 'org.example.music',
      'kind': 'provider',
      'manifest': manifest,
      'srcUrl': 'https://example.test/renamed.js',
    });
    final restored = PluginCatalogItem.fromJson(plugin.toJson());
    expect(restored.id, 'org.example.music');
    expect(restored.kind, 'provider');
    expect(restored.sourceId, 'example.v1');
    expect(restored.displayName, 'Example Music');
    expect(restored.author, 'Original author');
    expect(restored.displayVersion, '2.1.0');
    expect(restored.displaySourceNames, ['example.v1']);
    expect(restored.apiVersion, 2);
    expect(restored.capabilities, ['search', 'media.prepare', 'media.resolve']);
    expect(restored.manifest, manifest);
    expect(restored.description, 'Complete metadata');
    expect(restored.hints['links.resolve'], ['Playlist URL']);
    expect(restored.userVariables.single['key'], 'token');
    expect(restored.searchTypesDeclared, isTrue);
    expect(restored.supportedSearchTypes, ['music']);
    expect(restored.toJson().containsKey('platform'), isFalse);
    expect(restored.toJson().containsKey('providerId'), isFalse);
    expect(restored.toJson().containsKey('methods'), isFalse);
  });
  test('resolver catalog preserves protocol compatibility without provider aliases', () {
    final manifest = {
      ..._manifest(),
      'kind': 'resolver',
      'sources': ['example.v1'],
      'capabilities': ['media.resolve'],
    }..remove('sourceId');
    final plugin = PluginCatalogItem.fromJson({
      'id': 'org.example.music',
      'kind': 'resolver',
      'manifest': manifest,
    });
    expect(plugin.sources, ['example.v1']);
    expect(plugin.sourceId, isNull);
    expect(plugin.manifest, manifest);
  });
  test('persisted LX display metadata preserves its original version and platforms', () {
    final manifest = {
      ..._manifest(),
      'kind': 'resolver',
      'version': '1.0.0',
      'sources': ['wy.v1', 'qq.v1', 'kg.v1', 'kw.v1', 'mg.v1'],
      'capabilities': ['media.resolve'],
      'conversion': {
        'format': 'lx-to-v2',
        'version': 1,
        'originalVersion': 'v3.2 beta',
      },
    }..remove('sourceId');
    final item = PluginCatalogItem.fromJson({
      'id': manifest['id'],
      'kind': 'resolver',
      'manifest': manifest,
    });
    final restored = PluginCatalogItem.fromJson(item.toJson());
    expect(restored.version, '1.0.0');
    expect(restored.displayVersion, 'v3.2 beta');
    expect(restored.displaySourceNames, ['WY', 'QQ', 'KG', 'KW', 'MG']);
    expect(restored.sources, ['wy.v1', 'qq.v1', 'kg.v1', 'kw.v1', 'mg.v1']);
    expect(restored.manifest, manifest);
  });

  test('missing or unrelated conversion versions use the runtime version', () {
    for (final conversion in [
      null,
      {'format': 'lx-to-v2'},
      {'format': 'lx-to-v2', 'originalVersion': '   '},
      {'format': 'lx-to-v2', 'originalVersion': 123},
      {'format': 'other', 'originalVersion': 'v9'},
    ]) {
      final item = PluginCatalogItem.fromJson({
        'id': 'org.example.music',
        'kind': 'provider',
        'manifest': {..._manifest(), 'conversion': conversion},
      });
      expect(item.displayVersion, '2.1.0');
    }
  });
}
