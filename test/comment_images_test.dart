import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'dart:ui' as ui;

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/data/model/music_comment.dart';
import 'package:baka_music/features/comments/comment_images.dart';
import 'package:baka_music/player/artwork_network.dart';
import 'package:baka_music/features/comments/music_comments_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

final _png = base64Decode(
  'iVBORw0KGgoAAAANSUhEUgAAAAIAAAABCAIAAAB7QOjdAAAAD0lEQVR4nGNkYPjPwMAAAAQKAQHOAd3hAAAAAElFTkSuQmCC',
);

Map<String, dynamic> _comment(
  String id, {
  String content = '',
  List<Map<String, dynamic>>? images,
  List<Map<String, dynamic>> replies = const [],
  Map<String, dynamic>? quote,
}) => {
  'id': id,
  'nickName': 'Listener',
  'avatar': '',
  'comment': content,
  'location': '',
  'replies': replies,
  'quote': quote,
  'images': ?images,
};

class _Http extends HttpOverrides {
  final requests = <Uri>[];
  final replies = <String, Completer<Uint8List>>{};
  @override
  HttpClient createHttpClient(SecurityContext? context) => _Client(this);
}

class _Client implements HttpClient {
  _Client(this.owner);
  final _Http owner;
  @override
  Future<HttpClientRequest> getUrl(Uri url) async {
    owner.requests.add(url);
    return _Request(
      owner.replies[url.toString()]?.future ?? Future.value(_png),
    );
  }

  @override
  set connectionTimeout(Duration? value) {}
  @override
  void close({bool force = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Headers implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Request implements HttpClientRequest {
  _Request(this.bytes);
  final Future<Uint8List> bytes;
  @override
  final headers = _Headers();
  @override
  Future<HttpClientResponse> close() async => _Response(await bytes);
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _Response extends Stream<List<int>> implements HttpClientResponse {
  _Response(this.bytes);
  final Uint8List bytes;
  @override
  int get statusCode => 200;
  @override
  int get contentLength => bytes.length;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int>)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) => Stream<List<int>>.value(bytes).listen(
    onData,
    onError: onError,
    onDone: onDone,
    cancelOnError: cancelOnError,
  );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  late _Http http;
  setUp(() {
    http = _Http();
    HttpOverrides.global = http;
  });
  tearDown(() {
    HttpOverrides.global = null;
  });

  test('old comments and normalized image metadata deserialize', () {
    expect(MusicComment.fromJson(_comment('old')).images, isEmpty);
    final image = MusicComment.fromJson(
      _comment(
        'image',
        images: [
          {
            'url': 'https://image.test/full',
            'thumbnailUrl': 'https://image.test/thumb',
            'width': 300,
            'height': 600,
          },
        ],
      ),
    ).images.single;
    expect(image.url, 'https://image.test/full');
    expect(image.thumbnailUrl, 'https://image.test/thumb');
    expect(image.width, 300);
    expect(image.height, 600);
  });

  testWidgets(
    'controlled thumbnails load; original previews fit, zoom and close on back',
    (tester) async {
      const thumb = 'https://image.test/controlled-thumb';
      const full = 'https://image.test/controlled-full';
      final pending = Completer<Uint8List>();
      http.replies[thumb] = pending;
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
      await tester.pump();
      expect(http.requests.map((uri) => uri.toString()), [thumb]);
      expect(find.byIcon(Icons.image_outlined), findsOneWidget);
      final completedBytes = fetchArtworkBytesCached(thumb);
      await tester.runAsync(() async {
        pending.complete(_png);
        await expectLater(completedBytes, completion(_png));
      });
      await tester.pump(const Duration(milliseconds: 20));
      await tester.pumpAndSettle();
      expect(peekArtworkBytes(thumb), isNotNull);
      expect(find.byType(Image), findsOneWidget);
      await tester.tap(find.byType(InkWell));
      await tester.pumpAndSettle();
      expect(http.requests.map((uri) => uri.toString()), [thumb, full]);
      await tester.runAsync(() => fetchArtworkBytesCached(full));
      await tester.pumpAndSettle();
      final preview = find.descendant(
        of: find.byType(InteractiveViewer),
        matching: find.byType(Image),
      );
      final image = tester.widget<Image>(preview);
      expect(image.fit, BoxFit.contain);
      final provider = image.image as ResizeImage;
      expect(provider.policy, ResizeImagePolicy.fit);
      expect(provider.width, 2048);
      expect(provider.height, 2048);
      final viewer = tester.widget<InteractiveViewer>(
        find.byType(InteractiveViewer),
      );
      expect(viewer.maxScale, greaterThan(1));
      // A two-finger gesture exercises the viewer's actual transform.
      final center = tester.getCenter(find.byType(InteractiveViewer));
      final first = await tester.startGesture(
        center - const Offset(30, 0),
        pointer: 1,
      );
      final second = await tester.startGesture(
        center + const Offset(30, 0),
        pointer: 2,
      );
      await tester.pump();
      await first.moveTo(center - const Offset(90, 0));
      await second.moveTo(center + const Offset(90, 0));
      await tester.pump();
      expect(
        tester
            .widget<Transform>(
              find
                  .descendant(
                    of: find.byType(InteractiveViewer),
                    matching: find.byType(Transform),
                  )
                  .first,
            )
            .transform
            .getMaxScaleOnAxis(),
        greaterThan(1),
      );
      await first.up();
      await second.up();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(find.byType(CommentImages), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'real comments render text images, image-only, replies and quotations at large text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 900);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      List<Map<String, dynamic>> images(String name) => [
        {'url': 'https://image.test/$name'},
      ];
      await tester.pumpWidget(
        MaterialApp(
          builder: (context, child) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(2)),
            child: child!,
          ),
          home: MusicCommentsPage(
            track: Track(providerId: 'fixture', id: 1, title: 'Song'),
            loader: (_, _, _, {replyContext}) async => MusicCommentPage([
              MusicComment.fromJson(
                _comment(
                  'root',
                  content: 'With photo',
                  images: images('root'),
                  replies: [_comment('reply', images: images('reply'))],
                  quote: _comment('quote', images: images('quote')),
                ),
              ),
              MusicComment.fromJson(_comment('only', images: images('only'))),
              MusicComment.fromJson(_comment('legacy', content: 'Old comment')),
            ], null),
          ),
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('With photo'), findsOneWidget);
      expect(find.byType(CommentImages), findsAtLeastNWidgets(2));
      await tester.scrollUntilVisible(
        find.byType(ExpansionTile),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      final replyHeader = find
          .descendant(
            of: find.byType(ExpansionTile),
            matching: find.byType(ListTile),
          )
          .first;
      await tester.ensureVisible(replyHeader);
      await tester.pumpAndSettle();
      await tester.tap(replyHeader);
      await tester.pumpAndSettle();
      expect(http.requests.any((uri) => uri.path == '/reply'), isTrue);
      await tester.scrollUntilVisible(
        find.text('Old comment'),
        180,
        scrollable: find.byType(Scrollable).first,
      );
      expect(http.requests.any((uri) => uri.path == '/only'), isTrue);
      expect(http.requests.any((uri) => uri.path == '/quote'), isTrue);
      expect(find.text('Old comment'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'failed image bytes show a natural placeholder and preview remains dismissible',
    (tester) async {
      const url = 'https://image.test/failure';
      final pending = Completer<Uint8List>();
      http.replies[url] = pending;
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CommentImages(
              images: [
                MusicCommentImage.fromJson({'url': url}),
              ],
            ),
          ),
        ),
      );
      pending.completeError(StateError('unavailable'));
      await tester.pumpAndSettle();
      expect(find.byIcon(Icons.broken_image_outlined), findsOneWidget);
      await tester.tap(find.byType(InkWell));
      await tester.pumpAndSettle();
      await tester.tap(find.byIcon(Icons.close_rounded));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );

  for (final dimensions in [(800, 80), (80, 800), (3, 2)]) {
    testWidgets('preview preserves aspect and animation at $dimensions', (
      tester,
    ) async {
      final url = 'https://image.test/aspect-${dimensions.$1}-${dimensions.$2}';
      final bytes = await tester.runAsync(() async {
        if (dimensions == (3, 2)) {
          return base64Decode(
            'R0lGODlhAwACAIEAAP8AAAAAAAAAAAAAACH/C05FVFNDQVBFMi4wAwEAAAAh+QQACgAAACwAAAAAAwACAAAIBgABCBwYEAAh+QQBCgABACwAAAAAAwACAIEAAP8AAAAAAAAAAAAIBgABCBwYEAA7',
          );
        }
        final recorder = ui.PictureRecorder();
        Canvas(recorder).drawColor(Colors.blue, BlendMode.src);
        final picture = recorder.endRecording();
        final image = await picture.toImage(dimensions.$1, dimensions.$2);
        final data = await image.toByteData(format: ui.ImageByteFormat.png);
        image.dispose();
        picture.dispose();
        return data!.buffer.asUint8List();
      });
      http.replies[url] = Completer<Uint8List>()..complete(bytes!);
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: CommentImages(
              images: [
                MusicCommentImage.fromJson({'url': url}),
              ],
            ),
          ),
        ),
      );
      await tester.runAsync(() => fetchArtworkBytesCached(url));
      await tester.pump();
      await tester.tap(find.byType(InkWell));
      // Animated images intentionally keep producing frames; do not settle.
      await tester.pump(const Duration(milliseconds: 300));
      await tester.runAsync(() async {
        await Future<void>.delayed(const Duration(milliseconds: 30));
      });
      await tester.pump(const Duration(milliseconds: 100));
      final raw = tester.widget<RawImage>(
        find.descendant(
          of: find.byType(InteractiveViewer),
          matching: find.byType(RawImage),
        ),
      );
      expect(raw.image, isNotNull);
      expect(
        raw.image!.width / raw.image!.height,
        dimensions.$1 / dimensions.$2,
      );
      expect(raw.fit, BoxFit.contain);
      await tester.pumpWidget(const SizedBox.shrink());
      expect(tester.takeException(), isNull);
    });
  }

  testWidgets('failed thumbnail uses original through the shared byte loader', (
    tester,
  ) async {
    const thumb = 'https://image.test/failing-thumbnail';
    const full = 'https://image.test/thumbnail-fallback-original';
    final pending = Completer<Uint8List>();
    http.replies[thumb] = pending;
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: CommentImages(
            images: [
              MusicCommentImage.fromJson({'url': full, 'thumbnailUrl': thumb}),
            ],
          ),
        ),
      ),
    );
    await tester.runAsync(() async {
      pending.completeError(StateError('thumbnail unavailable'));
      await Future<void>.delayed(const Duration(milliseconds: 10));
    });
    await tester.runAsync(() => fetchArtworkBytesCached(full));
    await tester.pumpAndSettle();
    expect(http.requests.map((uri) => uri.toString()), [thumb, full]);
    expect(find.byType(Image), findsOneWidget);
    expect(find.byIcon(Icons.broken_image_outlined), findsNothing);
    expect(tester.takeException(), isNull);
  });
}
