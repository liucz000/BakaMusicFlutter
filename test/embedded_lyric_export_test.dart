import 'dart:io';
import 'dart:convert';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/download/download_postprocess.dart';
import 'package:baka_music/download/embedded_lyric_options.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/v2_fixture.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'option decoding rejects ambiguous orders and freezes restored lists',
    () {
      final restored = EmbeddedLyricOptions.fromJson(
        EmbeddedLyricOptions.legacy.toJson(),
      )!;
      expect(restored.order, EmbeddedLyricOptions.legacy.order);
      expect(() => restored.order.clear(), throwsUnsupportedError);
      for (final order in [
        [],
        ['original', 'original'],
        ['unknown'],
      ]) {
        expect(
          EmbeddedLyricOptions.fromJson({
            'order': order,
            'wordByWord': false,
            'romanizationWordByWord': false,
          }),
          isNull,
        );
      }
      expect(EmbeddedLyricOptions.fromJson(null), isNull);
      final original = const EmbeddedLyricOptions();
      final next = original.copyWith(wordByWord: false);
      expect(original.wordByWord, isTrue);
      expect(next.wordByWord, isFalse);
    },
  );

  test(
    'configured embedded tags differ from unchanged rich LRC sidecar',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensure({});
      await bridge.importPlugin(
        'embedded-export-fixture.js',
        v2Fixture(
          id: 'fixture.embeddedexport',
          capabilities: ['lyrics.get'],
          handlers: r'''lyrics:{get:async({entity})=>entity.id==='empty'
        ? {rawLrc:'[00:01.000]Original only'} : ({
        rawLrc:'[00:01.000]<00:01.000>Hello<00:02.000> world<00:03.000>',
        translation:'[00:01.000]Translation',
        romanization:'[00:01.000]Romanization'
      })}''',
        ),
      );
      final track = Track(
        providerId: 'fixture.embeddedexport',
        id: 'embedded-export',
        title: 'Export test',
      );
      final text = await bridge.getLyric(track);
      expect(text.nativeLines, isNotEmpty);
      final options = const EmbeddedLyricOptions(
        order: [EmbeddedLyricPart.translation, EmbeddedLyricPart.original],
        wordByWord: false,
        romanizationWordByWord: false,
      );
      final expected = await bridge.exportEmbeddedLyrics(
        text,
        options.toJson(),
      );
      expect(expected, '[00:01.000]Translation\n[00:01.000]Hello world');
      expect(text.downloadLrc, contains('Romanization'));
      expect(text.downloadLrc, contains('<00:01.000>'));

      final root = await Directory.systemTemp.createTemp('embedded-export-');
      addTearDown(() => root.delete(recursive: true));
      final file = await File(
        'rust/crates/baka-ffi/tests/tag_fixtures/tone.flac',
      ).copy('${root.path}/song.flac');
      final result = await postprocessDownloadedTrack(
        filePath: file.path,
        track: track,
        bridge: bridge,
        options: DownloadPostprocessOptions(
          writeCover: false,
          writeLyricFile: true,
          embeddedLyrics: options,
        ),
      );
      expect(result.warnings, isEmpty);
      expect(
        await File(result.lyricFilePath!).readAsString(),
        text.downloadLrc,
      );
      // FLAC Vorbis-comment lyrics are UTF-8 text in the actual audio file.
      final tags = utf8.decode(await file.readAsBytes(), allowMalformed: true);
      expect(tags, contains(expected));
      expect(tags, isNot(contains('Romanization')));
      expect(tags, isNot(contains('<00:01.000>')));

      final missing = await postprocessDownloadedTrack(
        filePath: file.path,
        track: Track(
          providerId: 'fixture.embeddedexport',
          id: 'empty',
          title: 'Empty',
        ),
        bridge: bridge,
        options: const DownloadPostprocessOptions(
          writeCover: false,
          embeddedLyrics: EmbeddedLyricOptions(
            order: [EmbeddedLyricPart.romanization],
          ),
        ),
      );
      expect(missing.warnings, contains('未写入歌词：没有所选类型的歌词'));
    },
  );
}
