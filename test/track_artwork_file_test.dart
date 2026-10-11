import 'dart:io';
import 'dart:typed_data';

import 'package:baka_music/widgets/track_artwork.dart';
import 'package:flutter/material.dart';
import 'package:flutter_miuix/miuix.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('local artwork reuses decoded file images on frame zero', (
    tester,
  ) async {
    final directory = (await tester.runAsync(
      () => Directory.systemTemp.createTemp('baka-file-cover-'),
    ))!;
    addTearDown(() => directory.delete(recursive: true));
    final file = File('${directory.path}/cover.png');
    await tester.runAsync(() async {
      await file.writeAsBytes(
        await File('rust/crates/baka-ffi/tests/tag_fixtures/cover.png')
            .readAsBytes(),
      );
    });
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(home: const SizedBox(key: ValueKey('cover-host'))),
      ),
    );
    final context = tester.element(find.byKey(const ValueKey('cover-host')));
    final provider = ResizeImage.resizeIfNeeded(
      (48 * MediaQuery.devicePixelRatioOf(context)).round(),
      null,
      LocalArtworkFileImage(File.fromUri(file.uri)),
    );
    await tester.runAsync(() => precacheImage(provider, context));
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(home: TrackArtwork(url: file.uri.toString())),
      ),
    );
    expect(find.byType(FutureBuilder<Uint8List>), findsNothing);
    final image = tester.widget<Image>(find.byType(Image));
    expect(image.image, isA<ResizeImage>());
    expect((image.image as ResizeImage).imageProvider, isA<FileImage>());
    expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pumpWidget(
      MiuixSystemTheme(
        child: MaterialApp(home: TrackArtwork(url: file.uri.toString())),
      ),
    );
    expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
    await tester.pumpWidget(const SizedBox());
  });
}
