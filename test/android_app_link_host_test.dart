import 'package:baka_music/services/app_link.dart';
import 'package:baka_music/services/player_service.dart';
import 'package:baka_music/services/workspace_runtime.dart';
import 'package:baka_music/widgets/workspace_controls_scope.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/ui/app.dart';
import 'package:baka_music/widgets/android_app_link_host.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const channel = MethodChannel('shortcut-host-test');
  late ValueNotifier<AppLinkWorkspaceState> workspace;
  late List<String> pending;
  late List<(AppLinkTarget, WorkspaceMode)> delivered;
  var takes = 0;

  setUp(() {
    workspace = ValueNotifier(
      const AppLinkWorkspaceState(mode: WorkspaceMode.local),
    );
    pending = [];
    delivered = [];
    takes = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, (call) async {
          expect(call.method, 'takePending');
          takes++;
          return pending.isEmpty ? null : pending.removeAt(0);
        });
  });
  tearDown(() {
    workspace.dispose();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(channel, null);
  });

  Widget host({bool supported = true, bool navigate = false}) => BakaApp(
    home: AndroidAppLinkHost(
      supported: supported,
      decoder: (raw) async => AppLink.parse(raw),
      channel: channel,
      workspace: workspace,
      onDeliver: navigate
          ? null
          : (link, mode) async {
              delivered.add((link.target, mode));
            },
      pageBuilder: (context, link, mode) => Scaffold(
        appBar: AppBar(title: Text(link.target.name)),
        body: Text('shortcut ${link.target.name} ${mode.name}'),
      ),
      child: const Scaffold(body: Text('Listening')),
    ),
  );
  Future<void> notify(WidgetTester tester) async {
    await tester.binding.defaultBinaryMessenger.handlePlatformMessage(
      channel.name,
      const StandardMethodCodec().encodeMethodCall(
        const MethodCall('linksChanged'),
      ),
      (_) {},
    );
    await tester.pumpAndSettle();
  }

  testWidgets(
    'asynchronous native decoder keeps parameterized search and error recovery',
    (tester) async {
      pending.addAll([
        'malformed',
        'bakamusic://search?keyword=keep&type=album',
      ]);
      final links = <AppLink>[];
      await tester.pumpWidget(
        BakaApp(
          home: AndroidAppLinkHost(
            supported: true,
            channel: channel,
            workspace: workspace,
            decoder: (raw) async {
              if (raw == 'malformed') throw const FormatException('bad link');
              return const AppLink(
                target: AppLinkTarget.search,
                keyword: 'keep',
                kind: 'album',
              );
            },
            onDeliver: (link, mode) async => links.add(link),
            child: const Scaffold(body: Text('Listening')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(links.single.keyword, 'keep');
      expect(links.single.kind, 'album');
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'blocked online link remains owned through explicit workspace switch',
    (tester) async {
      pending.add('bakamusic://entity');
      await tester.pumpWidget(
        BakaApp(
          home: AndroidAppLinkHost(
            supported: true,
            channel: channel,
            workspace: workspace,
            decoder: (_) async => const AppLink(target: AppLinkTarget.entity),
            pageBuilder: (_, _, _) =>
                const Scaffold(body: Text('Blocked link')),
            child: const Scaffold(body: Text('Listening')),
          ),
        ),
      );
      await tester.pumpAndSettle();
      workspace.value = const AppLinkWorkspaceState(
        mode: WorkspaceMode.local, operational: false, busy: true,
      );
      await tester.pumpAndSettle();
      expect(find.text('Blocked link'), findsOneWidget);
      workspace.value = const AppLinkWorkspaceState(mode: WorkspaceMode.online);
      await tester.pumpAndSettle();
      expect(find.text('Blocked link'), findsOneWidget);
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await tester.pumpAndSettle();
      workspace.value = const AppLinkWorkspaceState(mode: WorkspaceMode.local);
      await tester.pumpAndSettle();
      workspace.value = const AppLinkWorkspaceState(mode: WorkspaceMode.online);
      await tester.pumpAndSettle();
      expect(find.text('Listening'), findsOneWidget);
      expect(find.text('Blocked link'), findsNothing);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets(
    'cold delivery waits for operational idle workspace and keeps all shortcuts',
    (tester) async {
      workspace.value = const AppLinkWorkspaceState(
        mode: WorkspaceMode.local,
        operational: false,
      );
      pending.addAll(['bakamusic://search', 'bakamusic://favorites']);
      await tester.pumpWidget(host());
      await tester.pumpAndSettle();
      expect(takes, 0);
      workspace.value = const AppLinkWorkspaceState(
        mode: WorkspaceMode.local,
        busy: true,
      );
      await tester.pumpAndSettle();
      expect(takes, 0);
      workspace.value = const AppLinkWorkspaceState(mode: WorkspaceMode.local);
      await tester.pumpAndSettle();
      expect(delivered, [
        (AppLinkTarget.search, WorkspaceMode.local),
        (AppLinkTarget.favorites, WorkspaceMode.local),
      ]);
      await tester.pumpWidget(const SizedBox());
    },
  );

  testWidgets('warm links use current workspace and reject search arguments', (
    tester,
  ) async {
    await tester.pumpWidget(host());
    await tester.pumpAndSettle();
    pending.addAll([
      'bakamusic://search?keyword=music',
      'https://example.com',
      'bakamusic://history',
    ]);
    await notify(tester);
    workspace.value = const AppLinkWorkspaceState(mode: WorkspaceMode.online);
    pending.add('bakamusic://settings');
    await notify(tester);
    expect(delivered, [
      (AppLinkTarget.history, WorkspaceMode.local),
      (AppLinkTarget.settings, WorkspaceMode.online),
    ]);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'paused intents wait for resume and handler detaches on disposal',
    (tester) async {
      await tester.pumpWidget(host());
      await tester.pumpAndSettle();
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      pending.add('bakamusic://search');
      await notify(tester);
      expect(delivered, isEmpty);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pumpAndSettle();
      expect(delivered, [(AppLinkTarget.search, WorkspaceMode.local)]);
      await tester.pumpWidget(const SizedBox());
      final previous = takes;
      pending.add('bakamusic://history');
      await notify(tester);
      expect(takes, previous);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets('unsupported platforms do not register or read Android inbox', (
    tester,
  ) async {
    pending.add('bakamusic://settings');
    await tester.pumpWidget(host(supported: false));
    await notify(tester);
    expect(takes, 0);
    expect(delivered, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets(
    'root shortcut pages retain the exact workspace settings owners',
    (tester) async {
      final runtime = _UnusedRuntime();
      final player = _UnusedPlayer();
      final downloads = ValueNotifier(3);
      WorkspaceControlsScope? actual;
      pending.add('bakamusic://settings');
      await tester.pumpWidget(
        BakaApp(
          home: WorkspaceControlsScope(
            runtime: runtime,
            player: player,
            activeDownloads: downloads,
            child: AndroidAppLinkHost(
              supported: true,
              decoder: (raw) async => AppLink.parse(raw),
              channel: channel,
              workspace: workspace,
              pageBuilder: (_, _, _) => Builder(
                builder: (context) {
                  actual = WorkspaceControlsScope.maybeOf(context);
                  return const Scaffold(body: Text('Scoped settings'));
                },
              ),
              child: const Scaffold(body: Text('Listening')),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Scoped settings'), findsOneWidget);
      expect(actual?.runtime, same(runtime));
      expect(actual?.player, same(player));
      expect(actual?.activeDownloads, same(downloads));
      downloads.value = 4;
      expect(actual?.activeDownloads.value, 4);
      await tester.pumpWidget(const SizedBox());
      downloads.dispose();
    },
  );

  testWidgets(
    'repeated shortcuts replace only their own route and workspace switch removes stale page',
    (tester) async {
      pending.add('bakamusic://search');
      await tester.pumpWidget(host(navigate: true));
      await tester.pumpAndSettle();
      expect(find.text('shortcut search local'), findsOneWidget);
      pending.add('bakamusic://favorites');
      await notify(tester);
      expect(find.text('shortcut favorites local'), findsOneWidget);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Listening'), findsOneWidget);
      pending.add('bakamusic://history');
      await notify(tester);
      final navigator = tester.state<NavigatorState>(
        find.byType(Navigator).first,
      );
      navigator.push(
        MaterialPageRoute<void>(
          builder: (_) => const Scaffold(body: Text('Unrelated')),
        ),
      );
      await tester.pumpAndSettle();
      pending.add('bakamusic://settings');
      await notify(tester);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Unrelated'), findsOneWidget);
      navigator.pop();
      await tester.pumpAndSettle();
      expect(find.text('Listening'), findsOneWidget);
      pending.add('bakamusic://history');
      await notify(tester);
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(channel, (_) async {
            throw PlatformException(code: 'temporarily_unavailable');
          });
      workspace.value = const AppLinkWorkspaceState(mode: WorkspaceMode.online);
      await tester.pumpAndSettle();
      expect(find.text('shortcut history local'), findsNothing);
      expect(find.text('Listening'), findsOneWidget);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );
}

class _UnusedRuntime implements WorkspaceRuntime {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _UnusedPlayer implements PlayerService {
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}
