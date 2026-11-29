import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:audio_service/audio_service.dart';
import 'package:baka_music/services/media_artwork_publisher.dart';
import 'package:baka_music/player/artwork_network.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const item = MediaItem(id: 'song', title: 'Song');
  late Directory root;
  late MediaArtworkPublisher owner;
  MediaItem? visible;
  late List<MediaItem> published;
  late Map<String, Completer<Uint8List>> responses;
  late Map<String, int> requests;
  late bool managed;
  late int epoch;
  late Completer<MediaItem> ready;

  setUp(() async {
    root = await Directory.systemTemp.createTemp('baka-media-artwork-test-');
    visible = null;
    published = [];
    responses = {};
    requests = {};
    managed = true;
    epoch = 0;
    ready = Completer<MediaItem>();
    owner = MediaArtworkPublisher(
      current: () => visible,
      publish: (value) {
        visible = value;
        published.add(value);
        if (value.artUri?.scheme == 'file' && !ready.isCompleted) {
          ready.complete(value);
        }
      },
      managed: () => managed,
      scope: (url) => '$epoch:$url',
      temporaryDirectory: () async => root,
      fetch: (url) {
        requests[url] = (requests[url] ?? 0) + 1;
        return responses.putIfAbsent(url, Completer<Uint8List>.new).future;
      },
    );
  });
  tearDown(() async {
    for (final response in responses.values) {
      if (!response.isCompleted) response.complete(Uint8List.fromList([1]));
    }
    await owner.close();
    await root.delete(recursive: true);
  });
  MediaItem remote(String path, {String id = 'song'}) => item.copyWith(
    id: id,
    artUri: Uri.parse('https://cover.test/$path'),
    artHeaders: {'Token': 'fixture'},
  );

  test('20 MiB artwork remains publishable to OS media clients', () async {
    final source = remote('twenty-mib');
    owner.update(source);
    responses[source.artUri.toString()]!.complete(
      Uint8List(artworkResponseByteLimit),
    );
    final result = await ready.future.timeout(const Duration(seconds: 5));
    expect(
      await File.fromUri(result.artUri!).length(),
      artworkResponseByteLimit,
    );
    expect(result.artHeaders, isNull);
    ready = Completer<MediaItem>();
    owner.update(source);
    expect((await ready.future).artUri, result.artUri);
    expect(requests[source.artUri.toString()], 1);
  });

  test(
    'managed publication is prompt and sends only a generated local artifact',
    () async {
      final source = remote('a');
      owner.update(source);
      expect(visible!.id, 'song');
      expect(visible!.artUri, isNull);
      expect(visible!.artHeaders, isNull);
      visible = visible!.copyWith(
        title: 'Bluetooth line',
        duration: const Duration(minutes: 3),
      );
      responses[source.artUri.toString()]!.complete(
        Uint8List.fromList([1, 2, 3]),
      );
      final result = await ready.future.timeout(const Duration(seconds: 3));
      expect(await File.fromUri(result.artUri!).readAsBytes(), [1, 2, 3]);
      expect(result.title, 'Bluetooth line');
      expect(result.duration, const Duration(minutes: 3));
      expect(result.artHeaders, isNull);
      expect(
        published.every(
          (value) => value.artUri == null || value.artUri!.scheme == 'file',
        ),
        isTrue,
      );
      final path = result.artUri;
      ready = Completer<MediaItem>();
      owner.update(source.copyWith(title: 'Updated metadata'));
      expect((await ready.future).artUri, path);
      expect(requests[source.artUri.toString()], 1);
      await owner.close();
      expect(await File.fromUri(path!).exists(), isFalse);
    },
  );

  test(
    'superseded source cannot publish over a new track even with same media id',
    () async {
      final a = remote('a');
      final b = remote('b');
      owner.update(a);
      owner.update(b);
      responses[a.artUri.toString()]!.complete(Uint8List.fromList([1]));
      responses[b.artUri.toString()]!.complete(Uint8List.fromList([2]));
      final result = await ready.future.timeout(const Duration(seconds: 3));
      expect(await File.fromUri(result.artUri!).readAsBytes(), [2]);
      expect(
        published.where((value) => value.artUri?.scheme == 'file').length,
        1,
      );
    },
  );

  test('epoch invalidation rejects delayed bytes and a fresh publication can retry', () async {
    final source = remote('a');
    owner.update(source);
    epoch++;
    responses[source.artUri.toString()]!.complete(Uint8List.fromList([1]));
    await owner.close();
    expect(visible!.artUri, isNull);
    expect(await root.list().toList(), isEmpty);
  });

  test(
    'file art bypasses fetching and unsafe file forms are withheld',
    () async {
      final local = File('${root.path}/user.png');
      await local.writeAsBytes([1]);
      owner.update(
        item.copyWith(artUri: local.uri, artHeaders: {'Cookie': 'fixture'}),
      );
      expect(visible!.artUri, local.uri);
      expect(visible!.artHeaders, isNull);
      for (final uri in [
        'file://server/share/a',
        'file:////server/share/a',
        'file:///tmp/a%5Cb',
        'file:///tmp/a?remote=yes',
        'file:///tmp/a#fragment',
        'data:image/png,aa',
      ]) {
        owner.update(item.copyWith(artUri: Uri.parse(uri)));
        expect(visible!.artUri, isNull);
      }
      expect(requests, isEmpty);
      await owner.close();
      expect(await local.exists(), isTrue);
    },
  );

  test(
    'legacy publication preserves remote URI and headers without new work',
    () {
      managed = false;
      final source = remote('legacy');
      owner.update(source);
      expect(visible, source);
      expect(requests, isEmpty);
    },
  );

  test('owned byte cache evicts old artifacts and retains the currently published file', () async {
    final paths = <Uri>[];
    for (var i = 0; i < 3; i++) {
      ready = Completer<MediaItem>();
      final source = remote('large-$i');
      owner.update(source);
      responses[source.artUri.toString()]!.complete(Uint8List(9 * 1024 * 1024));
      paths.add(
        (await ready.future.timeout(const Duration(seconds: 3))).artUri!,
      );
    }
    await pumpEventQueue();
    expect(await File.fromUri(paths.first).exists(), isFalse);
    expect(await File.fromUri(paths[1]).exists(), isTrue);
    expect(await File.fromUri(paths.last).exists(), isTrue);
    expect(visible!.artUri, paths.last);
  });

  test(
    'failed cover keeps usable metadata and close prevents late publication',
    () async {
      final source = remote('a');
      owner.update(source);
      responses[source.artUri.toString()]!.completeError(
        StateError('cancelled'),
      );
      await owner.close();
      expect(visible!.title, 'Song');
      expect(visible!.artUri, isNull);
      final count = published.length;
      owner.update(item.copyWith(title: 'late'));
      expect(published.length, count);
    },
  );
}
