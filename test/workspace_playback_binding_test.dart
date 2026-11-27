import 'support/v2_fixture.dart';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/quality_resolver.dart';
import 'package:baka_music/services/workspace_playback_binding.dart';
import 'package:baka_music/services/workspace_plugin_binding.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late RustBridge bridge;
  late WorkspaceService policy;
  late WorkspacePlaybackBinding binding;
  late WorkspacePluginBinding plugins;
  const platform = 'fixture.workspaceplayback';
  final track = Track(platform: platform, id: 1, title: 'One');
  final denied = throwsA(anyOf(isA<StateError>(), isA<RustBridgeException>()));
  Future<void> online() async {
    await policy.unlock(confirmed: true);
    await policy.switchMode(WorkspaceMode.online);
  }

  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    bridge = await RustBridge.ensureCore();
    policy = WorkspaceService.native(bridge);
    await policy.restore();
    await online();
    plugins = WorkspacePluginBinding(policy: policy, bridge: bridge);
    await bridge.importPlugin(
      'workspace-playback.js',
      v2Fixture(
        id: platform,
        capabilities: ['media.resolve', 'auth.status'],
        metadata: {
          'supportedQualities': ['128k'],
        },
        prelude: 'let count=0;',
        handlers: """media:{resolve:async ({entity})=>{count++;return {url:'https://example.test/'+entity.id+'.wav'}}},auth:{status:async()=>count}""",
      ),
    );
    await policy.restoreLocalOnly();
  });
  setUp(() {
    binding = WorkspacePlaybackBinding(policy: policy, bridge: bridge);
  });
  tearDown(() async {
    await policy.restoreLocalOnly();
    binding.dispose();
  });
  tearDownAll(() {
    plugins.dispose();
    policy.dispose();
  });

  test(
    'local source resolution is rejected before provider invocation',
    () async {
      await expectLater(QualityResolver(bridge).resolveDetailed(track), denied);
      await online();
      expect(await bridge.callEntry(platform, 'auth.status', [{}]), 0);
    },
  );

  test(
    'online cache cannot survive local revocation or online reentry',
    () async {
      await online();
      final resolver = QualityResolver(bridge);
      expect(
        (await resolver.resolveDetailed(track)).diagnostics['cacheHit'],
        false,
      );
      expect(
        (await resolver.resolveDetailed(track)).diagnostics['cacheHit'],
        true,
      );
      await policy.switchMode(WorkspaceMode.local);
      await expectLater(resolver.resolveDetailed(track), denied);
      await policy.switchMode(WorkspaceMode.online);
      expect(
        (await resolver.resolveDetailed(track)).diagnostics['cacheHit'],
        false,
      );
    },
  );

  test('native worker rejects stale or wrong capability permits and missing binding', () async {
    await online();
    final original = await bridge.playbackPermitProvider!();
    final artwork = await policy.acquire(WorkspaceNetworkCapability.artwork);
    final request = {
      'platform': platform,
      'track': track.toPluginJson(),
      'preferred': '128k',
      'fallback': false,
    };
    await expectLater(
      bridge.callEntry('', '__playbackResolve', [
        {...request, 'permit': artwork.toNativeToken()},
      ]),
      denied,
    );
    await policy.switchMode(WorkspaceMode.local);
    await policy.switchMode(WorkspaceMode.online);
    await expectLater(
      bridge.callEntry('', '__playbackResolve', [
        {...request, 'permit': original},
      ]),
      denied,
    );
    await expectLater(
      bridge.callEntry('', '__playbackResolve', [request]),
      denied,
    );
  });

  test(
    'native prefetch acquires Stream permit and shares the current epoch cache',
    () async {
      await online();
      final next = Track(platform: platform, id: 2, title: 'Two');
      bridge.playbackQueue({
        'command': 'replace',
        'index': 0,
        'tracks': [
          {'platform': platform, 'raw': track.toPluginJson()},
          {'platform': platform, 'raw': next.toPluginJson()},
        ],
      });
      final token = bridge.beginPlaybackRequest();
      final previous =
          await bridge.callEntry(platform, 'auth.status', [{}]) as int;
      await bridge.playbackProgress(
        token: token,
        positionMs: 45000,
        durationMs: 60000,
        playing: true,
        preferred: '128k',
      );
      final resolved = await QualityResolver(bridge)
          .resolveDetailed(next, preferred: '128k', fallback: true);
      expect(resolved.diagnostics['cacheHit'], true);
      expect(
        await bridge.callEntry(platform, 'auth.status', [{}]),
        previous + 1,
      );
      await policy.switchMode(WorkspaceMode.local);
      await expectLater(QualityResolver(bridge).resolveDetailed(next), denied);
    },
  );

  test('binding ownership requires revocation before removal', () async {
    expect(
      () => WorkspacePlaybackBinding(policy: policy, bridge: bridge),
      throwsStateError,
    );
    await online();
    expect(binding.dispose, throwsStateError);
    await policy.switchMode(WorkspaceMode.local);
    binding.dispose();
    binding.dispose();
    expect(bridge.playbackPermitProvider, isNull);
    await expectLater(QualityResolver(bridge).resolveDetailed(track), denied);
  });
}
