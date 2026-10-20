import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'presentation metadata follows selection; ordinary consumers survive',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensure({
        'test': r'''
        let calls = 0, releases = [];
        module.exports = {
          platform: 'Metadata',
          getMusicInfo: async t => {
            calls++;
            await new Promise(r => releases.push(r));
            return {...t, title: 'Updated'};
          },
          count: () => calls,
          release: () => { releases.splice(0).forEach(r => r()); return true; }
        };
      ''',
      });
      final track = Track(platform: 'Metadata', id: 1, title: 'Original');
      Future<void> waitForCalls(int expected) async {
        final deadline = Stopwatch()..start();
        while (true) {
          final actual = await bridge.callEntry('Metadata', 'count', []);
          if (actual == expected) return;
          if (deadline.elapsed > const Duration(seconds: 3)) {
            fail('Expected $expected metadata calls, observed $actual');
          }
          await Future<void>.delayed(const Duration(milliseconds: 2));
        }
      }

      final token = bridge.beginPlaybackRequest();
      final obsolete = bridge.getMusicInfo(track, playbackToken: token);
      await waitForCalls(1);
      final nextToken = bridge.beginPlaybackRequest();
      expect(await obsolete.timeout(const Duration(seconds: 1)), same(track));

      // A late isolate cannot dispatch the old selection's metadata.
      expect(
        await bridge.getMusicInfo(track, playbackToken: token),
        same(track),
      );
      expect(await bridge.callEntry('Metadata', 'count', []), 1);

      final current = bridge.getMusicInfo(track, playbackToken: nextToken);
      await waitForCalls(2);
      await bridge.callEntry('Metadata', 'release', []);
      expect((await current).title, 'Updated');

      final detail = bridge.getMusicInfo(track);
      await waitForCalls(3);
      bridge.beginPlaybackRequest();
      await bridge.callEntry('Metadata', 'release', []);
      expect((await detail).title, 'Updated');
    },
  );
}
