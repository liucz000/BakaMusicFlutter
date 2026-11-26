import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('legacy catalog defaults preserve its source identity and label', () {
    final plugin = PluginCatalogItem.fromJson({
      'id': 'installed-legacy',
      'platform': 'Legacy Music',
      'version': '1.0.0',
    });
    expect(plugin.apiVersion, 1);
    expect(plugin.providerId, 'Legacy Music');
    expect(plugin.displayName, 'Legacy Music');
    expect(plugin.capabilities, isEmpty);
  });

  test('V2 catalog retains identity independently of display name', () {
    final plugin = PluginCatalogItem.fromJson({
      'id': 'installed-source',
      'platform': 'org.example.music',
      'providerId': 'org.example.music',
      'displayName': 'Example Music',
      'apiVersion': 2,
      'version': '2.1.0',
      'capabilities': ['search', 'media.resolve'],
      'manifest': {'apiVersion': 2, 'id': 'org.example.music'},
      'methods': ['search', 'getMediaSource'],
      'supportedSearchType': ['music'],
    });
    final restored = PluginCatalogItem.fromJson(plugin.toJson());
    expect(restored.id, 'installed-source');
    expect(restored.platform, 'org.example.music');
    expect(restored.providerId, 'org.example.music');
    expect(restored.displayName, 'Example Music');
    expect(restored.apiVersion, 2);
    expect(restored.capabilities, ['search', 'media.resolve']);
    expect(restored.manifest['id'], 'org.example.music');
    expect(restored.methods, ['search', 'getMediaSource']);
    expect(restored.searchTypesDeclared, isTrue);
    expect(restored.supportedSearchTypes, ['music']);
  });
}
