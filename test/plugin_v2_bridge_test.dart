import 'dart:io';

import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path_provider_platform_interface/path_provider_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

String _provider(String name, String version, {String id = 'example.music'}) =>
    '''
// @baka-provider 2
module.exports = {
  manifest: {apiVersion: 2, kind: 'provider', author: 'Fixture author', sourceId: 'fixture.v1', id: '$id', name: '$name', version: '$version',
    capabilities: ['search', 'collections.members']},
  handlers: {
    search: async (request) => ({items: [{id: 7, title: '$name', artist: 'Artist'}], nextCursor: null}),
    collections: {members: async (request) => ({
      items: [{id: request.cursor === null ? 1 : 2, title: '$name'}],
      nextCursor: request.cursor === null ? 'opaque-second' : null,
      total: 2
    })}
  }
};
''';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('V2 import, cursor call, independent update and rollback through Dart', () async {
    final directory = await Directory.systemTemp.createTemp('baka-v2-');
    final previousPaths = PathProviderPlatform.instance;
    PathProviderPlatform.instance = _Paths(directory.path);
    addTearDown(() async {
      PathProviderPlatform.instance = previousPaths;
      await directory.delete(recursive: true);
    });
    SharedPreferences.setMockInitialValues({});
    final bridge = await RustBridge.ensure({});
    await bridge.importPlugin('example.js', _provider('First', '1.0.0'));
    final first = bridge.pluginCatalog.single;
    expect(first.apiVersion, 2);
    expect(first.id, 'example.music');
    expect(first.displayName, 'First');
    final (tracks, cursor) = await bridge.search(first.id, 'song', null);
    expect(tracks.single.id, 7);
    expect(tracks.single.title, 'First');
    expect(cursor, isNull);

    final page = await bridge.callProviderCapability(
      first.id,
      'collections.members',
      {
        'entity': {'id': 'playlist'},
        'kind': 'music',
        'cursor': null,
        'limit': 1,
      },
    ) as Map;
    expect(page['nextCursor'], 'opaque-second');
    final last = await bridge.callProviderCapability(
      first.id,
      'collections.members',
      {
        'entity': {'id': 'playlist'},
        'kind': 'music',
        'cursor': page['nextCursor'],
        'limit': 1,
      },
    ) as Map;
    expect(last['nextCursor'], isNull);
    expect((last['items'] as List).single['id'], 2);

    // Changing the filename still replaces the stable provider, preserving the
    // installation identity instead of duplicating saved library bindings.
    await bridge.importPlugin('renamed.js', _provider('Renamed', '1.1.0'));
    expect(bridge.pluginCatalog.single.id, first.id);
    expect(bridge.pluginCatalog.single.displayName, 'Renamed');
    await expectLater(
      bridge.importPlugin(
        'renamed.js',
        _provider('Wrong', '2.0.0', id: 'other.music'),
        expectedId: first.id,
      ),
      throwsA(isA<FormatException>()),
    );
    expect(bridge.pluginCatalog.single.id, 'example.music');
    expect(bridge.pluginCatalog.single.version, '1.1.0');
    await bridge.importPlugin('renamed.js', _provider('First', '1.0.0'));
    expect(bridge.pluginCatalog.single.version, '1.0.0');
    await bridge.restorePlugins();
    expect(bridge.pluginCatalog.single.apiVersion, 2);
    expect(bridge.pluginCatalog.single.manifest['id'], 'example.music');
    final (restored, _) = await bridge.search(first.id, 'song', null);
    expect(restored.single.title, 'First');
    // A normal import with a new manifest ID is a separate package, even at the
    // same locator; explicit expectedId above is the update rejection boundary.
    await bridge.importPlugin(
      'renamed.js',
      _provider('Other', '1.0.0', id: 'other.music'),
    );
    expect(
      bridge.pluginCatalog.map((p) => p.id),
      containsAll(['example.music', 'other.music']),
    );
    await expectLater(
      bridge.importPlugin(
        'old.js',
        "module.exports={platform:'Old',search:()=>[]}",
      ),
      throwsA(isA<RustBridgeException>()),
    );
    expect(bridge.pluginCatalog.length, 2);
    await bridge.removePlugin('other.music');
    await bridge.removePlugin(first.id);
  });
}

class _Paths extends PathProviderPlatform {
  _Paths(this.root);
  final String root;
  @override
  Future<String?> getApplicationSupportPath() async => root;
}
