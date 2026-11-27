import 'support/v2_fixture.dart';

import 'package:baka_music/player/artwork_network.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/workspace_application.dart';
import 'package:baka_music/services/workspace_library_binding.dart';
import 'package:baka_music/services/workspace_playback_binding.dart';
import 'package:baka_music/services/workspace_runtime.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/services/workspace_startup.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('application owns passive local bindings, repeatable producers and failed bootstrap cleanup', () async {
    SharedPreferences.setMockInitialValues({
      'plugins.sources.v1': 'damaged registry retained during local startup',
    });
    final bridge = await RustBridge.ensureCore();
    final policy = WorkspaceService.native(bridge);
    await policy.restore();
    var starts = 0, stops = 0;
    var failStart = false, failStop = false;
    final downloads = WorkspaceStartupStep(
      WorkspaceNetworkCapability.download,
      (owner, permit) async {
        expect(
          await owner.isCurrent(permit, WorkspaceNetworkCapability.download),
          true,
        );
        starts++;
        if (failStart) throw StateError('download_start_failed');
      },
      stop: () async {
        expect(policy.snapshot!.networkAllowed, false);
        stops++;
        if (failStop) throw StateError('download_stop_failed');
      },
    );
    final foreign = WorkspacePlaybackBinding(policy: policy, bridge: bridge);
    final foreignProvider = bridge.playbackPermitProvider;
    expect(
      () => WorkspaceApplication.attach(
        policy: policy,
        bridge: bridge,
        downloads: downloads,
      ),
      throwsStateError,
    );
    expect(artworkWorkspaceManaged, false);
    expect(bridge.playbackPermitProvider, same(foreignProvider));
    expect(bridge.pluginPermitProvider, isNull);
    expect(WorkspaceApplication.current, isNull);
    foreign.dispose();
    final foreignLibrary = WorkspaceLibraryBinding(
      policy: policy,
      bridge: bridge,
    );
    final foreignLibraryProvider = bridge.libraryPermitProvider;
    final foreignEpoch = bridge.libraryEpochProvider;
    expect(
      () => WorkspaceApplication.attach(
        policy: policy,
        bridge: bridge,
        downloads: downloads,
      ),
      throwsStateError,
    );
    expect(bridge.libraryPermitProvider, same(foreignLibraryProvider));
    expect(bridge.libraryEpochProvider, same(foreignEpoch));
    expect(bridge.pluginPermitProvider, isNull);
    expect(bridge.playbackPermitProvider, isNull);
    expect(artworkWorkspaceManaged, false);
    foreignLibrary.dispose();
    final application = WorkspaceApplication.attach(
      policy: policy,
      bridge: bridge,
      downloads: downloads,
    );
    addTearDown(() async {
      failStart = false;
      failStop = false;
      try {
        await application.close();
      } catch (_) {
        if (application.runtime.hasPendingCleanup) {
          await application.runtime.retryCleanup();
        }
      }
      application.dispose();
      policy.dispose();
    });
    expect(WorkspaceApplication.current, same(application));
    expect(
      () => WorkspaceApplication.attach(
        policy: policy,
        bridge: bridge,
        downloads: downloads,
      ),
      throwsStateError,
    );
    expect(artworkWorkspaceManaged, true);
    expect(bridge.playbackPermitProvider, isNotNull);
    expect(bridge.pluginPermitProvider, isNotNull);
    expect(bridge.libraryPermitProvider, isNotNull);
    expect(bridge.libraryEpochProvider, isNotNull);
    expect(starts, 0);
    expect(bridge.startupPluginError, isNull);
    expect(bridge.pluginCatalog, isEmpty);
    final prefs = await SharedPreferences.getInstance();
    expect(
      prefs.getString('plugins.sources.v1'),
      'damaged registry retained during local startup',
    );
    expect((await bridge.startupProfile())['runtimeStates'], isEmpty);
    final playbackProvider = bridge.playbackPermitProvider;
    final pluginProvider = bridge.pluginPermitProvider;
    final localCover = artworkCacheKey('file:///Music/art.png');
    await application.runtime.unlock(confirmed: true);
    await application.runtime.switchMode(WorkspaceMode.online);
    expect(starts, 1);
    expect(bridge.startupPluginError, isNotNull);
    await bridge.importPlugin(
      'application.js',
      v2Fixture(
        id: 'fixture.application',
        capabilities: ['auth.status'],
        prelude: 'let n=0;',
        handlers: 'auth:{status:async()=>++n}',
      ),
    );
    expect(
      await bridge.callEntry('fixture.application', 'auth.status', [{}]),
      1,
    );
    await application.runtime.switchMode(WorkspaceMode.local);
    expect(stops, 1);
    expect(artworkWorkspaceManaged, true);
    expect(bridge.playbackPermitProvider, same(playbackProvider));
    expect(bridge.pluginPermitProvider, same(pluginProvider));
    expect(artworkCacheKey('file:///Music/art.png'), localCover);
    await application.runtime.switchMode(WorkspaceMode.online);
    final id = bridge.pluginFor('fixture.application')!.id;
    expect(
      (await bridge.startupProfile())['runtimeStates'][id]['state'],
      'pending',
    );
    expect(
      await bridge.callEntry('fixture.application', 'auth.status', [{}]),
      1,
    );
    await application.runtime.switchMode(WorkspaceMode.local);
    failStart = true;
    await expectLater(
      application.runtime.switchMode(WorkspaceMode.online),
      throwsA(isA<WorkspaceRuntimeFailure>()),
    );
    expect(application.runtime.mode, WorkspaceMode.local);
    expect(application.runtime.hasPendingCleanup, false);
    expect(application.dispose, throwsStateError);
    failStart = false;
    await application.runtime.switchMode(WorkspaceMode.online);
    failStop = true;
    await expectLater(
      WorkspaceApplication.bootstrap((publish) async {
        publish(application);
        throw StateError('appearance_restore_failed');
      }),
      throwsA(
        isA<WorkspaceApplicationBootstrapFailure>().having(
          (failure) => failure.cause.toString(),
          'original cause',
          contains('appearance_restore_failed'),
        ),
      ),
    );
    expect(policy.nativeFaultConfirmed, true);
    expect(application.runtime.hasPendingCleanup, true);
    expect(WorkspaceApplication.current, same(application));
    expect(application.dispose, throwsStateError);
    failStop = false;
    await application.runtime.retryCleanup();
    expect(application.runtime.hasPendingCleanup, false);
    application.dispose();
    expect(WorkspaceApplication.current, isNull);
    expect(bridge.playbackPermitProvider, isNull);
    expect(bridge.pluginPermitProvider, isNull);
    expect(artworkWorkspaceManaged, false);
    expect(bridge.libraryPermitProvider, isNull);
    expect(bridge.libraryEpochProvider, isNull);
  });
}
