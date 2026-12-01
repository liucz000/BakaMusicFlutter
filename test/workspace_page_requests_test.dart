import 'support/v2_fixture.dart';

import 'dart:async';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/plugin_discovery.dart';
import 'package:baka_music/services/workspace_page_requests.dart';
import 'package:baka_music/services/workspace_plugin_binding.dart';
import 'package:baka_music/services/workspace_runtime.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: depend_on_referenced_packages
import 'package:shared_preferences_platform_interface/shared_preferences_platform_interface.dart';

class _RejectingRegistryStore extends InMemorySharedPreferencesStore {
  _RejectingRegistryStore(super.data) : super.withData();
  bool rejectNext = false;
  @override
  Future<bool> setValue(String valueType, String key, Object value) async {
    if (rejectNext && key == 'flutter.plugins.registry.v2') {
      rejectNext = false;
      return false;
    }
    return super.setValue(valueType, key, value);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'page waits cannot adopt a new online epoch and disposal revokes callbacks',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensureCore();
      final policy = WorkspaceService.native(bridge);
      await policy.restore();
      final binding = WorkspacePluginBinding(policy: policy, bridge: bridge);
      final runtime = WorkspaceRuntime(policy: policy, onlineSteps: []);
      final events = <bool>[];
      final requests = WorkspacePageRequests(
        bridge: bridge,
        runtime: runtime,
        onChanged: events.add,
      );
      addTearDown(() async {
        requests.dispose();
        await runtime.close();
        runtime.dispose();
        binding.dispose();
        policy.dispose();
      });
      expect(requests.capture(), isNull);
      await runtime.unlock(confirmed: true);
      expect(requests.capture(), isNull);
      await runtime.switchMode(WorkspaceMode.online);
      await bridge.importPlugin(
        'page.js',
        v2Fixture(
          id: 'fixture.page',
          capabilities: ['auth.status', 'search'],
          prelude: 'let n=0;',
          handlers: 'auth:{status:async()=>++n},search:async()=>({items:[],nextCursor:null})',
        ),
      );
      final lifecycle = requests.capture(needsPlugin: false)!;
      expect(await lifecycle.permit(), isNull);
      // A preference/debounce wait starts in epoch A, finishes in epoch B.
      final old = requests.capture()!;
      final token = await old.permit();
      await runtime.switchMode(WorkspaceMode.local);
      expect(old.current, false);
      expect(lifecycle.current, false);
      expect(requests.capture(), isNull);
      await runtime.switchMode(WorkspaceMode.online);
      expect(old.current, false);
      await expectLater(old.permit(), throwsStateError);
      await expectLater(
        bridge.callEntry('fixture.page', 'auth.status', [
          {},
        ], workspacePermit: token),
        throwsStateError,
      );
      expect(
        (await bridge.startupProfile())['runtimeStates'].values.single['state'],
        'pending',
      );
      final fresh = requests.capture()!;
      expect(
        await bridge.callEntry('fixture.page', 'auth.status', [
          {},
        ], workspacePermit: await fresh.permit()),
        1,
      );
      expect(fresh.current, true);
      await bridge.importPlugin(
        'recommendation.js',
        v2Fixture(
          id: 'fixture.recommendation',
          capabilities: ['discovery.playlistTags', 'discovery.playlists'],
          handlers: """discovery:{playlistTags:async()=>({items:[{id:'tag'}],nextCursor:null}),playlists:async()=>({items:[{id:1,title:'Fixture'}],nextCursor:null})}""",
        ),
      );
      final provider = bridge.pluginPermitProvider!;
      var captures = 0;
      bridge.pluginPermitProvider = () {
        captures++;
        return policy
            .acquire(WorkspaceNetworkCapability.plugin)
            .then((permit) => permit.toNativeToken());
      };
      try {
        final cards = await PluginDiscovery(bridge)
            .recommendations('fixture.recommendation');
        expect(cards.single.title, 'Fixture');
        expect(captures, 1);
      } finally {
        bridge.pluginPermitProvider = provider;
      }
      // Admission may itself still be pending when local -> online completes.
      final captured = Completer<void>();
      final release = Completer<void>();
      bridge.pluginPermitProvider = () async {
        final token = (await policy.acquire(WorkspaceNetworkCapability.plugin))
            .toNativeToken();
        captured.complete();
        await release.future;
        return token;
      };
      final pending = requests.capture()!;
      await captured.future;
      await runtime.switchMode(WorkspaceMode.local);
      await runtime.switchMode(WorkspaceMode.online);
      release.complete();
      await expectLater(pending.permit(), throwsStateError);
      bridge.pluginPermitProvider = provider;

      // Catalog presentation does not revoke a live request, but a same-ID
      // execution update does so immediately, before native/prefs work settles.
      final beforeContext = requests.capture()!;
      final beforePresentation = requests.capture(needsPlugin: false)!;
      final beforeEvents = events.length;
      bridge.catalogRevision.value++;
      expect(beforeContext.current, isTrue);
      expect(beforePresentation.current, isTrue);
      expect(events.length, beforeEvents);
      final update = bridge.setPluginVariables('fixture.page', {
        'account': 'second',
      });
      expect(beforeContext.current, isFalse);
      expect(beforePresentation.current, isFalse);
      expect(requests.capture(), isNull);
      await update;
      expect(events.length, beforeEvents + 1);
      await expectLater(beforeContext.permit(), throwsStateError);
      final afterContext = requests.capture()!;
      bridge.catalogRevision.value++;
      expect(afterContext.current, isTrue);
      expect(events.length, beforeEvents + 1);

      final originalStore = SharedPreferencesStorePlatform.instance;
      final rejectedStore = _RejectingRegistryStore(
        await originalStore.getAll(),
      );
      SharedPreferencesStorePlatform.instance = rejectedStore;
      try {
        final beforeRollback = requests.capture()!;
        final rollbackEvents = events.length;
        rejectedStore.rejectNext = true;
        await expectLater(
          bridge.setPluginVariables('fixture.page', {'account': 'rejected'}),
          throwsStateError,
        );
        expect(rejectedStore.rejectNext, isFalse);
        expect(beforeRollback.current, isFalse);
        expect(requests.active, isTrue);
        expect(requests.capture()!.current, isTrue);
        expect(events.length, rollbackEvents + 1);
      } finally {
        SharedPreferencesStorePlatform.instance = originalStore;
        await (await SharedPreferences.getInstance()).reload();
      }

      // Removing a stopped entry must publish only after the mutation guard
      // clears, so open pages do not get stranded in their inactive branch.
      final beforeRemoval = events.length;
      await bridge.removeLegacyPlugin('missing-stopped-entry');
      expect(bridge.pluginMutationInProgress, isFalse);
      expect(requests.active, isTrue);
      expect(requests.capture()!.current, isTrue);
      expect(events.skip(beforeRemoval), isNot(contains(false)));

      final discovery = PluginDiscovery(bridge);
      final firstEpoch = await discovery.recommendationTags(
        'fixture.recommendation',
      );
      await runtime.switchMode(WorkspaceMode.local);
      await runtime.switchMode(WorkspaceMode.online);
      final nextEpoch = await discovery.recommendationTags(
        'fixture.recommendation',
      );
      expect(nextEpoch, isNot(same(firstEpoch)));

      requests.dispose();
      expect(fresh.current, false);
      await expectLater(fresh.permit(), throwsStateError);
      expect(events, containsAllInOrder([true, false, true]));
    },
  );

  test(
    'permit errors are observed while caller is still waiting on preferences',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensureCore();
      final release = Completer<Map<String, dynamic>>();
      final previous = bridge.pluginPermitProvider;
      bridge.pluginPermitProvider = () => release.future;
      final requests = WorkspacePageRequests(bridge: bridge, onChanged: (_) {});
      addTearDown(() {
        requests.dispose();
        bridge.pluginPermitProvider = previous;
      });
      final request = requests.capture()!;
      release.completeError(StateError('admission_failed'));
      await Future<void>.delayed(Duration.zero);
      await expectLater(request.permit(), throwsStateError);
    },
  );
}
