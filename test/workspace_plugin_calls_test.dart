import 'support/v2_fixture.dart';

import 'dart:async';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/workspace_plugin_binding.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('every plugin worker retains its original dispatch permit and lyric caches stay within one epoch', () async {
    SharedPreferences.setMockInitialValues({});
    final bridge = await RustBridge.ensureCore();
    final policy = WorkspaceService.native(bridge);
    await policy.restore();
    final binding = WorkspacePluginBinding(policy: policy, bridge: bridge);
    final provider = bridge.pluginPermitProvider!;
    addTearDown(() async {
      bridge.pluginPermitProvider = provider;
      await policy.fault();
      binding.dispose();
      policy.dispose();
    });
    await policy.unlock(confirmed: true);
    await policy.switchMode(WorkspaceMode.online);
    await bridge.importPlugin(
      'calls.js',
      v2Fixture(
        id: 'fixture.calls',
        name: 'Calls',
        capabilities: [
          'search',
          'auth.status',
          'collections.get',
          'media.resolve',
          'lyrics.get',
        ],
        metadata: {
          'supportedQualities': ['128k'],
        },
        prelude: 'let calls=0,lyrics=0;',
        handlers: """search: async request => {

        calls++; return {items:[{id:1,title:request.query,artist:'Fixture'}],nextCursor:null};
      }, auth: {status: async () => ++calls}, collections: {get: async () => lyrics},
      media: {resolve: async () => {calls++; return {url:'https://example.test/original'};}},
      lyrics: {get: async () => ({rawLrc:'[00:00.00]lyric '+(++lyrics)})}""",
      ),
    );
    final track = Track.fromJson({
      'id': 1,
      'title': 'fixture',
      'artist': 'Fixture',
    }, providerId: 'fixture.calls');
    final operations = <Future<Object?> Function()>[
      () => bridge.callEntry('fixture.calls', 'auth.status', [
        {'mode': 'count'},
      ]),
      () => bridge.search('fixture.calls', 'deferred', null),
      () => bridge.getMediaSource(track),
      () => bridge.getLyric(track),
    ];
    for (final operation in operations) {
      final captured = Completer<void>();
      final release = Completer<void>();
      bridge.pluginPermitProvider = () async {
        final permit = await policy.acquire(WorkspaceNetworkCapability.plugin);
        captured.complete();
        await release.future;
        return permit.toNativeToken();
      };
      final request = operation();
      final rejection = expectLater(request, throwsStateError);
      await captured.future;
      await policy.switchMode(WorkspaceMode.local);
      await policy.switchMode(WorkspaceMode.online);
      release.complete();
      await rejection;
      bridge.pluginPermitProvider = provider;
      final profile = await bridge.callEntry('', '__startupProfile', []) as Map;
      expect(
        (profile['runtimeStates'] as Map).values.single['state'],
        'pending',
      );
      expect(
        await bridge.callEntry('fixture.calls', 'auth.status', [
          {'mode': 'count'},
        ]),
        1,
        reason: 'the expired worker never executes in the replacement context',
      );
    }
    final original = await policy.acquire(WorkspaceNetworkCapability.plugin);
    await policy.switchMode(WorkspaceMode.local);
    await policy.switchMode(WorkspaceMode.online);
    await expectLater(
      bridge.callEntry('fixture.calls', 'auth.status', [
        {'mode': 'count'},
      ], workspacePermit: original.toNativeToken()),
      throwsStateError,
    );
    await expectLater(
      bridge.search(
        'fixture.calls',
        'old',
        null,
        workspacePermit: original.toNativeToken(),
      ),
      throwsStateError,
    );
    final current = await policy.acquire(WorkspaceNetworkCapability.plugin);
    expect(
      await bridge.callEntry('fixture.calls', 'auth.status', [
        {'mode': 'count'},
      ], workspacePermit: current.toNativeToken()),
      1,
    );
    final (tracks, end) = await bridge.search('fixture.calls', 'fresh', null);
    expect(end, isNull);
    expect(tracks.single.title, 'fresh');
    expect(
      (await bridge.getMediaSource(track)).url,
      'https://example.test/original',
    );
    expect((await bridge.getLyric(track)).rawLrc, contains('lyric 1'));
    expect((await bridge.getLyric(track)).rawLrc, contains('lyric 1'));
    expect(await bridge.callEntry('fixture.calls', 'collections.get', [{}]), 1);
    await policy.switchMode(WorkspaceMode.local);
    await policy.switchMode(WorkspaceMode.online);
    expect(await bridge.callEntry('fixture.calls', 'collections.get', [{}]), 0);
    expect((await bridge.getLyric(track)).rawLrc, contains('lyric 1'));
    expect(
      await bridge.callEntry('fixture.calls', 'collections.get', [{}]),
      1,
      reason:
          'new epoch fetches lyrics instead of borrowing a cached old result',
    );
    bridge.pluginPermitProvider = () async =>
        throw StateError('must_not_acquire_for_local_metadata');
    expect(await bridge.callEntry('', '__startupProfile', []), isA<Map>());
    bridge.pluginPermitProvider = null;
    await expectLater(
      bridge.callEntry('fixture.calls', 'auth.status', [
        {'mode': 'count'},
      ]),
      throwsA(
        isA<RustBridgeException>().having(
          (error) => error.message,
          'message',
          'workspace_permit_required',
        ),
      ),
    );
    bridge.pluginPermitProvider = provider;
  });
}
