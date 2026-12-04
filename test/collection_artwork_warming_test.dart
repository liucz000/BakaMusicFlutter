import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:baka_music/features/collections/collection_page.dart';
import 'package:baka_music/player/artwork_network.dart';
import 'package:baka_music/player/collection_cover.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/workspace_service.dart';
import 'package:shared_preferences/shared_preferences.dart';
// ignore: deprecated_member_use
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

class _RealHttp extends HttpOverrides {}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late HttpServer server;
  final gates = <String, Completer<void>>{};
  final calls = <String, int>{};
  late Uint8List red, blue;

  setUp(() async {
    gates.clear();
    calls.clear();
    Uint8List png(int r, int b) => Uint8List.fromList(
      img.encodePng(
        img.fill(img.Image(width: 8, height: 8), color: img.ColorRgb8(r, 0, b)),
      ),
    );
    red = png(255, 0);
    blue = png(0, 255);
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((request) async {
      final path = request.uri.path;
      calls.update(path, (n) => n + 1, ifAbsent: () => 1);
      await gates[path]?.future;
      if (path == '/http-error') {
        request.response.statusCode = 500;
      } else {
        request.response.add(
          path == '/invalid'
              ? [1, 2, 3]
              : path == '/seed'
              ? red
              : blue,
        );
      }
      await request.response.close();
    });
  });
  tearDown(() async {
    for (final gate in gates.values) {
      if (!gate.isCompleted) gate.complete();
    }
    await server.close(force: true);
  });

  String url(String path) => 'http://127.0.0.1:${server.port}$path';
  Finder headerImage() => find.descendant(
    of: find.byType(SliverAppBar),
    matching: find.byType(Image),
  );
  Uint8List? shown(WidgetTester tester) {
    if (headerImage().evaluate().isEmpty) return null;
    final provider =
        tester.widget<Image>(headerImage().first).image as ResizeImage;
    return (provider.imageProvider as MemoryImage).bytes;
  }

  Future<void> until(WidgetTester tester, bool Function() ready) async {
    for (var i = 0; i < 200 && !ready(); i++) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 5)),
      );
      await tester.pump(const Duration(milliseconds: 16));
    }
    expect(ready(), isTrue);
  }

  Widget view(String artwork, String seed) => CollectionView(
    artwork: artwork,
    previewArtwork: seed,
    title: 'Singer',
    subtitle: 'Artist',
    count: 0,
    loadedCount: 0,
    itemCount: 0,
    itemBuilder: (_, _) => const SizedBox(),
    onBack: () {},
    onRefresh: () {},
  );
  Future<void> mount(WidgetTester tester, Widget child) async {
    tester.view.physicalSize = const Size(430, 900);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.reset);
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(home: Scaffold(body: child)),
      ),
    );
  }

  testWidgets(
    'cached entry warms exact header decode without fetching cold images',
    (tester) async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final bytes = await tester.runAsync(
          () => fetchArtworkBytesCached(url('/seed')),
        );
        late BuildContext context;
        await mount(
          tester,
          Builder(
            builder: (value) {
              context = value;
              return const SizedBox();
            },
          ),
        );
        await tester.runAsync(
          () => warmCachedCollectionCover(context, url('/cold')),
        );
        expect(calls['/cold'], isNull);
        await tester.runAsync(
          () => warmCachedCollectionCover(context, url('/seed')),
        );
        expect(calls['/seed'], 1);
        expect(peekCollectionAccent(url('/seed')), isNotNull);
        final key = await collectionCoverImage(bytes!)
            .obtainKey(createLocalImageConfiguration(context));
        expect(
          PaintingBinding.instance.imageCache.statusForKey(key).keepAlive,
          isTrue,
        );
        gates['/original'] = Completer<void>();
        await mount(tester, view(url('/original'), url('/seed')));
        expect(identical(shown(tester), bytes), isTrue);
        final raw = find.descendant(
          of: headerImage(),
          matching: find.byType(RawImage),
        );
        expect(
          tester.widget<RawImage>(raw).image,
          isNotNull,
          reason:
              'first detail frame must already contain decoded preview pixels',
        );
        await until(tester, () => calls['/original'] == 1);
        gates['/original']!.complete();
        await until(
          tester,
          () => identical(shown(tester), peekArtworkBytes(url('/original'))),
        );
        expect(calls['/original'], 1);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }, _RealHttp());
    },
  );

  testWidgets(
    'pending seed survives hydration and stale original cannot replace a newer one',
    (tester) async {
      await HttpOverrides.runWithHttpOverrides(() async {
        gates['/seed'] = Completer<void>();
        gates['/old-original'] = Completer<void>();
        final artwork = ValueNotifier(url('/seed'));
        addTearDown(artwork.dispose);
        await mount(
          tester,
          ValueListenableBuilder<String>(
            valueListenable: artwork,
            builder: (_, value, _) => view(value, url('/seed')),
          ),
        );
        await until(tester, () => calls['/seed'] == 1);
        artwork.value = url('/old-original');
        await tester.pump();
        await until(tester, () => calls['/old-original'] == 1);
        gates['/seed']!.complete();
        await until(tester, () => shown(tester) != null);
        expect(
          identical(shown(tester), peekArtworkBytes(url('/seed'))),
          isTrue,
        );
        expect(
          calls['/seed'],
          1,
          reason: 'in-flight thumbnail HTTP must be shared',
        );
        artwork.value = url('/new-original');
        await tester.pump();
        await until(
          tester,
          () =>
              identical(shown(tester), peekArtworkBytes(url('/new-original'))),
        );
        final latest = shown(tester);
        gates['/old-original']!.complete();
        await until(
          tester,
          () => peekArtworkBytes(url('/old-original')) != null,
        );
        await tester.pump(const Duration(milliseconds: 100));
        expect(identical(shown(tester), latest), isTrue);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }, _RealHttp());
    },
  );

  for (final failure in ['/http-error', '/invalid']) {
    testWidgets('$failure retains decoded preview', (tester) async {
      await HttpOverrides.runWithHttpOverrides(() async {
        final seed = await tester.runAsync(
          () => fetchArtworkBytesCached(url('/seed')),
        );
        gates[failure] = Completer<void>();
        await mount(tester, view(url(failure), url('/seed')));
        await until(tester, () => calls[failure] == 1);
        gates[failure]!.complete();
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 100)),
        );
        await tester.pump();
        await until(
          tester,
          () => PaintingBinding.instance.imageCache.pendingImageCount == 0,
        );
        expect(identical(shown(tester), seed), isTrue);
        final raw = find.descendant(
          of: headerImage(),
          matching: find.byType(RawImage),
        );
        expect(tester.widget<RawImage>(raw).image, isNotNull);
        expect(tester.takeException(), isNull);
        await tester.pumpWidget(const SizedBox());
      }, _RealHttp());
    });
  }
  testWidgets(
    'workspace revocation clears preview and rejects a late original',
    (tester) async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await tester.runAsync(RustBridge.ensureCore);
      final policy = (await tester.runAsync(WorkspaceService.open))!;
      final binding = ArtworkWorkspaceBinding(policy: policy, bridge: bridge!);
      addTearDown(() async {
        await policy.restoreLocalOnly();
        binding.dispose();
      });
      await tester.runAsync(() async {
        await policy.unlock(confirmed: true);
        await policy.switchMode(WorkspaceMode.online);
        await fetchArtworkBytesCached(url('/seed'));
      });
      gates['/original'] = Completer<void>();
      await mount(tester, view(url('/original'), url('/seed')));
      await until(tester, () => calls['/original'] == 1);
      expect(shown(tester), isNotNull);
      await tester.runAsync(() => policy.switchMode(WorkspaceMode.local));
      await tester.pump();
      expect(headerImage(), findsNothing);
      gates['/original']!.complete();
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 50)),
      );
      await tester.pump();
      expect(headerImage(), findsNothing);
      expect(peekArtworkBytes(url('/original')), isNull);
      await tester.pumpWidget(const SizedBox());
      expect(tester.takeException(), isNull);
    },
  );
}
