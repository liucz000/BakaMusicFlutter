import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'failed LX preference writes restore runtime, flags and preference cache',
    () async {
      const channel = MethodChannel('plugins.flutter.io/shared_preferences');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      final saved = <String, Object>{};
      var failSave = false;
      var throwOnSave = false;
      messenger.setMockMethodCallHandler(channel, (call) async {
        final args = (call.arguments as Map?)?.cast<String, Object?>();
        switch (call.method) {
          case 'getAll':
            return Map<String, Object>.of(saved);
          case 'setString':
            if (failSave) {
              failSave = false;
              if (throwOnSave) throw PlatformException(code: 'write_failed');
              return false;
            }
            saved[args!['key'] as String] = args['value']!;
            return true;
          case 'remove':
            saved.remove(args!['key']);
            return true;
          default:
            throw StateError('Unexpected preferences call: ${call.method}');
        }
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      SharedPreferences.resetStatic();
      final bridge = await RustBridge.ensure({});
      await bridge.importPlugin(
        'native.js',
        "module.exports={platform:'QQ音乐',getMediaSource:async()=>({url:'https://example.test/native'})};",
      );
      final ids = <String>[];
      for (final name in ['First', 'Second']) {
        await bridge.importPlugin('$name.js', '''
/**
 * @name $name
 */
lx.on(lx.EVENT_NAMES.request,async()=> 'https://example.test/$name');
lx.send(lx.EVENT_NAMES.inited,{sources:{tx:{actions:['musicUrl'],qualitys:['128k']}}});
''');
        ids.add(bridge.installedPlugins.last['platform']!);
      }
      await bridge.setPluginEnabled(ids.first, true);
      final prefs = await SharedPreferences.getInstance();
      final before = prefs.getString('plugins.sources.v1');
      final installedBefore = bridge.installedPlugins;
      final track = Track(platform: 'QQ音乐', id: 1, title: 'Song');
      for (final shouldThrow in [false, true]) {
        throwOnSave = shouldThrow;
        failSave = true;
        await expectLater(
          bridge.setPluginEnabled(ids.last, true),
          throwsA(shouldThrow ? isA<PlatformException>() : isA<StateError>()),
        );
        expect(failSave, isFalse);
        expect(bridge.selectedLxId, ids.first);
        expect(bridge.installedPlugins, installedBefore);
        expect(prefs.getString('plugins.sources.v1'), before);
        expect(saved['flutter.plugins.sources.v1'], before);
        expect((await bridge.getMediaSource(track)).url, endsWith('/First'));
        await bridge.restorePlugins();
        expect(bridge.selectedLxId, ids.first);
        expect(bridge.installedPlugins, installedBefore);
      }
    },
  );
}
