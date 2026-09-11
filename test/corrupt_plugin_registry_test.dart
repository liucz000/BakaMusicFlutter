import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'corrupt registry leaves management available without overwriting prefs',
    () async {
      SharedPreferences.setMockInitialValues({'plugins.sources.v1': '{broken'});
      final bridge = await RustBridge.ensure({});
      expect(bridge.pluginCatalog, isEmpty);
      expect(bridge.startupPluginError, isNotNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.getString('plugins.sources.v1'), '{broken');
    },
  );
}
