import 'dart:convert';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/l10n/strings.dart';
import 'package:baka_music/plugins/plugin_display_name.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/v2_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('source labels are safe before the native registry is initialized', () {
    expect(RustBridge.isReady, isFalse);
    expect(pluginDisplayName('org.example.missing'), tr('音乐插件'));
    expect(
      pluginDisplayName('org.example.missing', fallbackName: 'Saved Music'),
      'Saved Music',
    );
    expect(
      pluginDisplayName(
        'org.example.missing',
        fallbackName: 'org.example.missing',
      ),
      tr('音乐插件'),
    );
    expect(pluginDisplayName(Track.localProviderId), tr('本地音乐'));
  });

  test('manifest names follow rename, disabled restore and removal', () async {
    SharedPreferences.setMockInitialValues({});
    final bridge = await RustBridge.ensure({});
    const first = 'org.example.first';
    const second = 'org.example.second';
    const protocol = 'shared.v1';
    Future<void> install(String id, String name) => bridge.importPlugin(
      '$id.js',
      v2Fixture(
        id: id,
        name: name,
        capabilities: ['search'],
        handlers: 'search: () => ({items: [], nextCursor: null})',
        metadata: {'sourceId': protocol},
      ),
    );

    final resolver = PluginCatalogItem.fromJson({
      'id': 'org.example.resolver',
      'kind': 'resolver',
      'manifest': {
        'apiVersion': 2,
        'id': 'org.example.resolver',
        'kind': 'resolver',
        'name': 'Shared resolver',
        'author': 'Fixture',
        'version': '1.0.0',
        'sources': [protocol, 'uninstalled.v1'],
        'capabilities': ['media.resolve'],
      },
    });
    addTearDown(() => bridge.removePlugins([first, second]));

    await install(first, 'First Music');
    await install(second, 'Second Music');
    expect(pluginDisplayName(first), 'First Music');
    expect(pluginSourceDisplayNames(bridge.pluginFor(first)!), ['First Music']);
    expect(pluginSourceDisplayNames(resolver), ['First Music', 'Second Music']);
    expect(bridge.pluginFor(first)!.sourceId, protocol);
    expect(bridge.pluginFor(second)!.sourceId, protocol);

    await install(first, 'Renamed Music');
    expect(pluginDisplayName(first), 'Renamed Music');
    expect(
      pluginDisplayName(first, fallbackName: 'Stale name'),
      'Renamed Music',
    );
    expect(pluginSourceDisplayNames(resolver), [
      'Renamed Music',
      'Second Music',
    ]);
    await bridge.setPluginEnabled(first, false);
    await bridge.restorePlugins();
    expect(bridge.pluginFor(first), isNull);
    expect(pluginDisplayName(first), 'Renamed Music');
    expect(pluginSourceDisplayNames(resolver), [
      'Renamed Music',
      'Second Music',
    ]);
    await expectLater(
      bridge.callEntry(first, 'search', const []),
      throwsA(
        isA<StateError>().having(
          (error) => error.message,
          'diagnostic source identity',
          'provider_unavailable:$first',
        ),
      ),
    );
    expect(bridge.installedPluginInfo(first)!.id, first);
    expect(bridge.installedPluginInfo(first)!.sourceId, protocol);
    final saved = jsonDecode(
      (await SharedPreferences.getInstance()).getString('plugins.registry.v2')!,
    );
    expect(jsonEncode(saved), contains(first));

    await bridge.removePlugin(first);
    expect(pluginDisplayName(first), tr('音乐插件'));
    expect(pluginDisplayName(first, fallbackName: first), tr('音乐插件'));
    expect(
      pluginDisplayName(first, fallbackName: 'Saved Music'),
      'Saved Music',
    );
    expect(pluginSourceDisplayNames(resolver), ['Second Music']);
    await bridge.removePlugin(second);
    expect(pluginSourceDisplayNames(resolver), [tr('音乐插件')]);
    expect(pluginDisplayName(protocol), tr('音乐插件'));
    for (final language in ['en', 'zh-Hant']) {
      activeLanguage = language;
      expect(pluginDisplayName(first), tr('音乐插件'));
      expect(pluginDisplayName(Track.localProviderId), tr('本地音乐'));
    }
    activeLanguage = 'zh-Hans';
  });
}
