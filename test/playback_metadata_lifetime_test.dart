import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/v2_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'presentation metadata follows selection; ordinary consumers survive',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensure({});
      await bridge.importPlugin(
        'metadata-lifetime.js',
        v2Fixture(
          id: 'test.metadata-lifetime',
          capabilities: ['entities.get', 'auth.status', 'auth.logout'],
          prelude: 'let calls=0,releases=[];',
          handlers: r"""
        entities:{get:async({entity:t})=>{calls++;await new Promise(r=>releases.push(r));return {...t,title:'Updated'}}},
        auth:{status:()=>calls,logout:()=>{releases.splice(0).forEach(r=>r());return true}}
      """,
        ),
      );
      final track = Track(
        providerId: 'test.metadata-lifetime',
        id: 1,
        title: 'Original',
      );
      Future<void> waitForCalls(int expected) async {
        final deadline = Stopwatch()..start();
        while (true) {
          final actual = await bridge.callProviderCapability(
            'test.metadata-lifetime',
            'auth.status',
            {},
          );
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
      expect(
        await bridge.callProviderCapability(
          'test.metadata-lifetime',
          'auth.status',
          {},
        ),
        1,
      );

      final current = bridge.getMusicInfo(track, playbackToken: nextToken);
      await waitForCalls(2);
      await bridge.callProviderCapability(
        'test.metadata-lifetime',
        'auth.logout',
        {},
      );
      expect((await current).title, 'Updated');

      final detail = bridge.getMusicInfo(track);
      await waitForCalls(3);
      bridge.beginPlaybackRequest();
      await bridge.callProviderCapability(
        'test.metadata-lifetime',
        'auth.logout',
        {},
      );
      expect((await detail).title, 'Updated');
    },
  );
}
