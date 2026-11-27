import 'support/v2_fixture.dart';

import 'dart:convert';
import 'dart:io';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/download/download_postprocess.dart';
import 'package:baka_music/rust/bridge.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'real FFI: encrypted QRC becomes enhanced sidecar; errors preserve file',
    () async {
      SharedPreferences.setMockInitialValues({});
      final bridge = await RustBridge.ensure({});
      await bridge.importPlugin(
        'lyric-download-fixture.js',
        v2Fixture(
          id: 'fixture.downloadlyric',
          capabilities: ['lyrics.get'],
          handlers: 'lyrics:{get:async ({entity})=>({rawLrc:entity.lyric,translation:entity.translation})}',
        ),
      );
      final platform = bridge.pluginCatalog.single.id;
      addTearDown(() => bridge.removePlugin(platform));
      final directory = await Directory.systemTemp.createTemp(
        'baka-lyric-download-',
      );
      addTearDown(() => directory.delete(recursive: true));
      final audio = File('${directory.path}/song.flac');
      final sidecar = File('${directory.path}/song.lrc');
      final vectors = jsonDecode(
        await File('rust/crates/baka-plugin-host/tests/qrc_vectors.json')
            .readAsString(),
      ) as List;
      Track track(String lyric) => Track(
        providerId: platform,
        id: 42,
        title: 'Song',
        raw: {'lyric': lyric, 'translation': '[00:01.00]Sunny day'},
      );
      final cipher = vectors[1]['encrypted'] as String;
      final result = await postprocessDownloadedTrack(
        filePath: audio.path,
        track: track(cipher),
        bridge: bridge,
        options: const DownloadPostprocessOptions(
          writeMetadata: false,
          writeLyricFile: true,
        ),
      );
      expect(result.warnings, isEmpty);
      expect(result.lyricFilePath, sidecar.path);
      final content = await sidecar.readAsString();
      expect(
        content,
        '[00:01.000]<00:01.000>晴<00:02.000>天<00:04.000>\n[00:01.000]Sunny day',
      );
      expect(content, isNot(contains(cipher)));

      final failed = await postprocessDownloadedTrack(
        filePath: audio.path,
        track: track('0' * 32),
        bridge: bridge,
        options: const DownloadPostprocessOptions(
          writeMetadata: false,
          writeLyricFile: true,
        ),
      );
      expect(failed.warnings, isNotEmpty);
      expect(failed.lyricFilePath, isNull);
      expect(await sidecar.readAsString(), content);

      final disabled = await postprocessDownloadedTrack(
        filePath: audio.path,
        track: track('0' * 32),
        bridge: bridge,
        options: const DownloadPostprocessOptions(
          writeMetadata: false,
          writeLyricFile: false,
        ),
      );
      expect(disabled.warnings, isEmpty);
      expect(disabled.lyricFilePath, isNull);
    },
  );
}
