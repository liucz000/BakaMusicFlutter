import 'dart:io';
import 'dart:convert';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/download/download_postprocess.dart';
import 'package:baka_music/download/embedded_lyric_options.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/local_library_service.dart';
import 'package:baka_music/services/local_media_resolver.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'support/v2_fixture.dart';

const _richSelectedLyrics =
    '<tt xmlns="http://www.w3.org/ns/ttml" '
    'xmlns:ttm="http://www.w3.org/ns/ttml#metadata"><body><div>'
    '<p begin="1s" end="4s" ttm:agent="v1">'
    '<span begin="1s" end="2s">Selected </span>'
    '<span begin="2s" end="4s">replacement lyric</span>'
    '<span ttm:role="x-translation">Main translation</span>'
    '<span ttm:role="x-roman"><span begin="1s" end="2s">Main </span>'
    '<span begin="2s" end="4s">romanization</span></span>'
    '<span ttm:role="x-bg" begin="1.5s" end="3.5s">'
    '<span begin="1.5s" end="2.5s">Background </span>'
    '<span begin="2.5s" end="3.5s">vocal</span>'
    '<span ttm:role="x-translation">Background translation</span>'
    '<span ttm:role="x-roman">Background romanization</span></span></p>'
    '<p begin="3s" end="5s" ttm:agent="v2">Duet reply'
    '<span ttm:role="x-translation">Duet translation</span>'
    '<span ttm:role="x-roman">Duet romanization</span></p>'
    '<p begin="6s" end="8s" ttm:agent="v1">Line timed ending'
    '<span ttm:role="x-translation">Ending translation</span>'
    '<span ttm:role="x-roman">Ending romanization</span></p>'
    '</div></body></tt>';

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
          handlers: r'''lyrics:{get:async({entity})=>entity.exported
        ? {rawLrc:entity.exported} : entity.id==='empty'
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
        format: EmbeddedLyricFormat.ttml,
        order: [EmbeddedLyricPart.translation, EmbeddedLyricPart.original],
        wordByWord: false,
        romanizationWordByWord: false,
      );
      final expected = await bridge.exportEmbeddedLyrics(
        text,
        options.toJson(),
      );
      expect(expected, contains('<tt '));
      expect(expected, contains('ttm:role="x-translation"'));
      expect(expected, contains('Translation'));
      expect(expected, contains('Hello world'));
      expect(expected, isNot(contains('Romanization')));
      expect(expected, isNot(contains('x-roman')));
      final selected = await bridge.getLyric(
        Track(
          providerId: track.providerId,
          id: 'selected-export',
          title: 'Selected export',
          raw: {'exported': expected},
        ),
      );
      expect(selected.nativeLines, hasLength(1));
      expect(selected.nativeLines!.single['lrc'], 'Hello world');
      expect(selected.nativeLines!.single['translation'], 'Translation');
      expect(selected.nativeLines!.single['romanization'], isNull);
      expect(selected.nativeLines!.single['hasWordTimeline'], isFalse);
      expect(
        selected.nativeLines!.single['hasRomanizationWordTimeline'],
        isFalse,
      );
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

  test(
    'complex and explicit TTML downloads roundtrip native semantics',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensure({});
      await bridge.importPlugin(
        'semantic-download-fixture.js',
        v2Fixture(
          id: 'fixture.semanticdownload',
          capabilities: ['lyrics.get'],
          handlers: 'lyrics:{get:async ({entity})=>({rawLrc:entity.lyric})}',
        ),
      );
      addTearDown(() => bridge.removePlugin('fixture.semanticdownload'));
      final track = Track(
        providerId: 'fixture.semanticdownload',
        id: 'semantic-download',
        title: 'Semantic download',
        raw: {'lyric': _richSelectedLyrics},
      );
      final online = await bridge.getLyric(track);
      expect(online.nativeLines, hasLength(4));
      expect(
        online.nativeLines!.where((line) => line['isBG'] == true),
        hasLength(1),
      );
      expect(
        online.nativeLines!.where((line) => line['isDuet'] == true),
        isNotEmpty,
      );
      final directory = await Directory.systemTemp.createTemp(
        'semantic-download-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final originals = await Directory('${directory.path}/originals').create();
      final nativeDirectory = await Directory('${directory.path}/library')
          .create();
      for (final options in [
        const DownloadPostprocessOptions(writeCover: false),
        const DownloadPostprocessOptions(
          writeCover: false,
          embeddedLyrics: null,
        ),
        const DownloadPostprocessOptions(
          writeCover: false,
          embeddedLyrics: EmbeddedLyricOptions.legacy,
        ),
      ]) {
        final file = await File(
          'rust/crates/baka-ffi/tests/tag_fixtures/tone.flac',
        ).copy('${directory.path}/default.flac');
        final result = await postprocessDownloadedTrack(
          filePath: file.path,
          track: track,
          bridge: bridge,
          options: options,
        );
        expect(result.warnings, isEmpty);
        final tags = utf8.decode(
          await file.readAsBytes(),
          allowMalformed: true,
        );
        expect(tags, contains('[00:01.000]'));
        expect(tags, contains('Main translation'));
        expect(tags, isNot(contains('<tt ')));
      }
      final variants = <String, DownloadPostprocessOptions>{
        'complex': const DownloadPostprocessOptions(
          writeCover: false,
          writeLyricFile: true,
          embeddedLyrics: EmbeddedLyricOptions(
            format: EmbeddedLyricFormat.complexTtml,
          ),
        ),
        'ttml': const DownloadPostprocessOptions(
          writeCover: false,
          writeLyricFile: true,
          embeddedLyrics: EmbeddedLyricOptions(
            format: EmbeddedLyricFormat.ttml,
          ),
        ),
      };
      for (final variant in variants.entries) {
        final file = await File(
          'rust/crates/baka-ffi/tests/tag_fixtures/tone.flac',
        ).copy('${originals.path}/${variant.key}.flac');
        final result = await postprocessDownloadedTrack(
          filePath: file.path,
          track: track,
          bridge: bridge,
          options: variant.value,
        );
        expect(result.warnings, isEmpty);
        expect(
          await File(result.lyricFilePath!).readAsString(),
          online.downloadLrc,
        );
        final tags = utf8.decode(
          await file.readAsBytes(),
          allowMalformed: true,
        );
        expect(tags, contains('ttm:role="x-translation"'));
        expect(tags, contains('ttm:role="x-roman"'));
        expect(tags, contains('ttm:role="x-bg"'));
      }
      var library = await LocalLibraryService.open(
        bridge: bridge,
        directory: nativeDirectory.path,
      );
      addTearDown(() => library.close());
      var source = await library.registerSource(
        label: 'Downloads',
        kind: LocalSourceKind.directory,
        grantRef: 'fixture',
      );
      source = await library.setSourceAvailability(
        source: source.id,
        generation: source.generation,
        availability: LocalSourceAvailability.available,
      );
      final root = await library.bindDirectoryImport(
        source: source.id,
        generation: source.generation,
        grantRef: 'fixture',
        directory: originals.path,
      );
      final scan = await library.startDirectoryImport(
        source: source.id,
        directory: root,
      );
      var sequence = '0';
      while (true) {
        final step = await library.stepDirectoryImport(
          scan,
          sequence: sequence,
        );
        sequence = step.nextSequence;
        if (step.complete) break;
      }
      await library.releaseDirectoryImport(scan);
      final assets = await library.page(source.id);
      expect(assets, hasLength(variants.length));
      Future<void> expectRoundtrip() async {
        final resolver = LocalMediaResolver(library);
        for (final asset in assets) {
          final local = LocalMediaResolver.track(
            asset,
            title: 'Downloaded song',
          );
          final lyrics = await resolver.resolveLyrics(local);
          expect(lyrics.rawLrc, contains('<tt '));
          expect(
            lyrics.parsedLines!.map((line) => line.text),
            online.parsedLines!.map((line) => line.text),
          );
          expect(
            (await library.resolveLyrics(asset.id))['lyrics']['parsedLines'],
            online.nativeLines,
            reason: 'Actual tags retain native semantics despite flattened LRC',
          );
        }
      }

      await expectRoundtrip();
      await library.close();
      library = await LocalLibraryService.open(
        bridge: bridge,
        directory: nativeDirectory.path,
      );
      source = await library.source(source.id);
      await library.bindDirectoryImport(
        source: source.id,
        generation: source.generation,
        grantRef: 'fixture',
        directory: originals.path,
      );
      await expectRoundtrip();
    },
  );
}
