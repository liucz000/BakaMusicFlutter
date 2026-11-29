import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/data/model/music_comment.dart';
import 'package:baka_music/features/comments/comment_images.dart';
import 'package:baka_music/features/comments/music_comments_page.dart';
import 'package:baka_music/player/artwork_network.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/workspace_runtime.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:baka_music/ui/adaptive/adaptive_page_route.dart';
import 'package:baka_music/ui/adaptive/app_page_transitions.dart';
import 'package:baka_music/ui/shell/workspace_shell.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAIAAAB7QOjdAAAAD0lEQVR4nGNkYPjPwMAAAAQKAQHOAd3hAAAAAElFTkSuQmCC',
);

void main() {
  LiveTestWidgetsFlutterBinding().framePolicy =
      LiveTestWidgetsFlutterBindingFramePolicy.onlyPumps;
  late RustBridge bridge;
  late WorkspaceService policy;
  late ArtworkWorkspaceBinding binding;
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    bridge = await RustBridge.ensureCore();
    policy = await WorkspaceService.open();
  });
  setUp(() {
    binding = ArtworkWorkspaceBinding(policy: policy, bridge: bridge);
  });
  tearDown(() async {
    if (policy.operational) await policy.restoreLocalOnly();
    binding.dispose();
  });

  Future<void> drive(
    WidgetTester tester,
    Future<void> Function() operation,
  ) async {
    var done = false;
    final pending = operation().whenComplete(() => done = true);
    for (var i = 0; i < 300 && !done; i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(done, true, reason: 'native policy transition completed');
    await pending;
  }

  Future<void> online(WidgetTester tester) async {
    await drive(tester, () => policy.unlock(confirmed: true));
    await drive(tester, () => policy.switchMode(WorkspaceMode.online));
  }

  Future<void> waitFor(WidgetTester tester, bool Function() condition) async {
    for (var attempt = 0; attempt < 200 && !condition(); attempt++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump();
    }
    expect(condition(), isTrue, reason: 'native artwork request completed');
  }

  int decodedImages(WidgetTester tester) => tester
      .widgetList<RawImage>(find.byType(RawImage, skipOffstage: false))
      .where((image) => image.image != null)
      .length;

  for (final (alreadyLoaded, originalFails) in [
    (true, false),
    (false, false),
    (true, true),
  ]) {
    testWidgets(
      'mounted thumbnails and open preview revoke ${alreadyLoaded ? "decoded" : "pending"} artwork and reacquire (originalFails: $originalFails)',
      (tester) async {
        final requests = <HttpRequest>[];
        var release = Completer<void>();
        final endpoint = await tester.runAsync(() async {
          final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
          server.listen((request) async {
            requests.add(request);
            await release.future;
            try {
              if (originalFails && request.uri.path == '/full') {
                request.response.statusCode = 502;
              } else {
                request.response.add(_png);
              }
              await request.response.close();
            } catch (_) {}
          });
          return server;
        });
        addTearDown(() => endpoint!.close(force: true));
        final thumb = 'http://127.0.0.1:${endpoint!.port}/thumb';
        final full = 'http://127.0.0.1:${endpoint.port}/full';
        await online(tester);
        if (alreadyLoaded) release.complete();
        await tester.pumpWidget(
          MaterialApp(
            home: Scaffold(
              body: CommentImages(
                images: [
                  MusicCommentImage.fromJson({
                    'url': full,
                    'thumbnailUrl': thumb,
                  }),
                ],
              ),
            ),
          ),
        );
        await waitFor(tester, () => requests.length == 1);
        if (alreadyLoaded) {
          await waitFor(tester, () => decodedImages(tester) == 1);
          await tester.pumpAndSettle();
          expect(find.byType(Image), findsOneWidget);
        }
        await tester.tap(find.byType(InkWell));
        await tester.pumpAndSettle();
        await waitFor(tester, () => requests.length == 2);
        if (alreadyLoaded) {
          await waitFor(tester, () => decodedImages(tester) == 2);
          await tester.pumpAndSettle();
          expect(find.byType(Image, skipOffstage: false), findsNWidgets(2));
        }
        await drive(tester, () => policy.switchMode(WorkspaceMode.local));
        // First frame after revocation must already discard decoded images,
        // including the Dialog that lives above the retained workspace tree.
        await tester.pump();
        expect(find.byType(Image, skipOffstage: false), findsNothing);
        expect(find.byType(RawImage, skipOffstage: false), findsNothing);
        await tester.pumpAndSettle();
        expect(requests, hasLength(2));
        expect(find.byType(Dialog), findsOneWidget);
        if (!alreadyLoaded) release.complete();
        release = Completer<void>();
        await online(tester);
        await tester.pump();
        expect(find.byType(Image, skipOffstage: false), findsNothing);
        await waitFor(tester, () => requests.length == 4);
        release.complete();
        await waitFor(tester, () => decodedImages(tester) == 2);
        await tester.pumpAndSettle();
        expect(find.byType(Image, skipOffstage: false), findsNWidgets(2));
        expect(requests.where((r) => r.uri.path == '/thumb'), hasLength(2));
        expect(requests.where((r) => r.uri.path == '/full'), hasLength(2));
        await tester.pumpWidget(const SizedBox.shrink());
        expect(tester.takeException(), isNull);
      },
    );
  }

  testWidgets(
    'real WorkspaceShell back closes picture then comments and preserves nested base',
    (tester) async {
      final calls = <MethodCall>[];
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        (call) async {
          calls.add(call);
          return null;
        },
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          SystemChannels.platform,
          null,
        ),
      );
      final runtime = WorkspaceRuntime(policy: policy, onlineSteps: []);
      const baseKey = ValueKey('comments-workspace-base');
      await tester.pumpWidget(
        MaterialApp(
          theme: ThemeData(
            platform: TargetPlatform.android,
            pageTransitionsTheme: appPageTransitionsTheme,
          ),
          home: WorkspaceShell(
            runtime: runtime,
            onlineBuilder: (_) => const SizedBox.shrink(),
            localBuilder: (context) => Scaffold(
              key: baseKey,
              body: TextButton(
                onPressed: () => Navigator.of(context).push(
                  AdaptivePageRoute<void>(
                    builder: (_) => MusicCommentsPage(
                      track: Track(providerId: 'fixture', id: 1, title: 'Song'),
                      loader: (_, _, _, {replyContext}) async =>
                          MusicCommentPage([
                            MusicComment.fromJson({
                              'id': 'picture',
                              'nickName': 'Listener',
                              'avatar': '',
                              'comment': '',
                              'location': '',
                              'replies': [],
                              'images': [
                                {'url': 'https://images.test/back-fixture'},
                              ],
                            }),
                          ], null),
                    ),
                  ),
                ),
                child: const Text('Open comments'),
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      final base = tester.element(find.byKey(baseKey));
      final nested = Navigator.of(base);
      await tester.tap(find.text('Open comments'));
      await tester.pumpAndSettle();
      await tester.tap(
        find.descendant(
          of: find.byType(CommentImages),
          matching: find.byType(InkWell),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(find.byType(NavigatorPopHandler<Object?>), findsWidgets);
      calls.clear();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(find.byType(MusicCommentsPage), findsOneWidget);
      expect(nested.canPop(), isTrue);
      expect(
        calls.where((call) => call.method == 'SystemNavigator.pop'),
        isEmpty,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(MusicCommentsPage), findsNothing);
      expect(tester.element(find.byKey(baseKey)), same(base));
      expect(nested.canPop(), isFalse);
      expect(
        calls.where((call) => call.method == 'SystemNavigator.pop'),
        isEmpty,
      );
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.element(find.byKey(baseKey)), same(base));
      expect(
        calls.where((call) => call.method == 'SystemNavigator.pop'),
        hasLength(1),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await drive(tester, runtime.close);
      runtime.dispose();
      expect(tester.takeException(), isNull);
    },
  );
}
