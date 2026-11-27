import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('routing accepts only exact manifest IDs and rejects display names or installation aliases', () async {
    SharedPreferences.setMockInitialValues({});
    final bridge = await RustBridge.ensure({});
    PluginCatalogItem item(String id) => PluginCatalogItem.fromJson({
      'id': id,
      'kind': 'provider',
      'manifest': {
        'apiVersion': 2,
        'kind': 'provider',
        'id': id,
        'name': 'Shared display',
        'author': 'Tests',
        'version': '1.0.0',
        'sourceId': 'fixture.v1',
        'capabilities': ['search'],
      },
    });
    final before = bridge.pluginCatalog;
    addTearDown(() => bridge.pluginCatalog = before);
    bridge.pluginCatalog = [item('test.first'), item('test.second')];
    expect(bridge.pluginFor('test.first')?.id, 'test.first');
    expect(bridge.pluginFor('test.second')?.id, 'test.second');
    for (final alias in [
      'Shared display',
      'installed-slot',
      'first',
      'fixture.v1',
      'Test.First',
      '',
    ]) {
      expect(bridge.pluginFor(alias), isNull, reason: alias);
      await expectLater(
        bridge.callEntry(alias, 'search', [
          {'query': 'x'},
        ]),
        throwsA(anything),
      );
    }
    expect(bridge.pluginFor('test.first')?.id, 'test.first');
  });
}
