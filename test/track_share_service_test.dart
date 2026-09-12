import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/track_share_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  final binding = TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'native share resolves fallback even without a provider installed',
    () async {
      SharedPreferences.setMockInitialValues({});
      await RustBridge.ensure({});
      Map? sent;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        TrackShareService.channel,
        (call) async {
          sent = call.arguments as Map;
          return true;
        },
      );
      addTearDown(
        () => binding.defaultBinaryMessenger.setMockMethodCallHandler(
          TrackShareService.channel,
          null,
        ),
      );
      final result = await TrackShareService.share(
        Track(platform: 'wy', id: 42, title: 'Song', artists: ['A']),
      );
      expect(result, TrackShareResult.opened);
      expect(sent, {
        'title': 'Song',
        'chooserTitle': '分享歌曲',
        'message': 'Song - A\nhttps://music.163.com/#/song?id=42',
      });
    },
  );
  for (final scenario in [
    'open',
    'unavailable',
    'throw',
    'clipboard-fail',
    'empty',
  ]) {
    test('share platform behavior: $scenario', () async {
      var copied = false, opened = false;
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        TrackShareService.channel,
        (call) async {
          opened = true;
          if (scenario == 'throw') throw PlatformException(code: 'unavailable');
          return scenario == 'open';
        },
      );
      binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          if (call.method == 'Clipboard.setData') {
            if (scenario == 'clipboard-fail') {
              throw PlatformException(code: 'clipboard');
            }
            copied = true;
            expect(
              (call.arguments as Map)['text'],
              'Song\nhttps://share.test/1',
            );
          }
          return null;
        },
      );
      addTearDown(() {
        binding.defaultBinaryMessenger.setMockMethodCallHandler(
          TrackShareService.channel,
          null,
        );
        binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        );
      });
      final result = await TrackShareService.present({
        'message': scenario == 'empty' ? '' : 'Song\nhttps://share.test/1',
      }, title: 'Song');
      expect(result, switch (scenario) {
        'open' => TrackShareResult.opened,
        'empty' || 'clipboard-fail' => TrackShareResult.failed,
        _ => TrackShareResult.copied,
      });
      expect(opened, scenario != 'empty');
      expect(copied, scenario == 'unavailable' || scenario == 'throw');
    });
  }
}
