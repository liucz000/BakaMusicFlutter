import 'dart:convert';

import 'package:baka_music/data/model/models.dart';
import 'package:baka_music/download/file_naming.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final track = Track(
    providerId: 'qq',
    id: '1',
    title: '烟火里的尘埃',
    artists: const ['郁欢'],
    album: '烟火里的尘埃',
  );

  test('defaults to title then artist', () {
    expect(defaultDownloadFileTemplate, '{title} - {artist}');
    expect(
      formatDownloadFileName(
        template: defaultDownloadFileTemplate,
        track: track,
      ),
      '烟火里的尘埃 - 郁欢',
    );
  });

  test('formats all supported template fields', () {
    expect(
      formatDownloadFileName(
        template:
            '{artist} - {title} - {album} - {quality} - {platform} - {id}',
        track: track,
        quality: '320k',
        providerName: 'QQ音乐',
      ),
      '郁欢 - 烟火里的尘埃 - 烟火里的尘埃 - 320k - QQ音乐 - 1',
    );
  });

  test('source names are sanitized while ownership stays unchanged', () {
    expect(
      formatDownloadFileName(
        template: '{platform} - {id}',
        track: track,
        providerName: ' 云/音乐:收藏 ',
      ),
      '云_音乐_收藏 - 1',
    );
    expect(track.providerId, 'qq');
    expect(track.id, '1');
  });

  test('missing source metadata and preview never expose provider IDs', () {
    for (final providerName in [null, '', '  ']) {
      expect(
        formatDownloadFileName(
          template: '{platform}',
          track: track,
          providerName: providerName,
        ),
        '音乐插件',
      );
    }
    expect(
      formatDownloadFileName(
        template: '{platform}',
        track: Track(
          providerId: Track.localProviderId,
          id: 'local-song',
          title: 'Song',
        ),
      ),
      '本地音乐',
    );
    expect(previewDownloadFileName('{platform}'), '音乐插件');
  });

  test('cleans illegal characters and dangling separators', () {
    final dirty = Track(
      providerId: 'x',
      id: 2,
      title: 'a/b:c',
      artists: const ['x*y'],
    );
    expect(
      formatDownloadFileName(
        template: '{title}-{album}-{artist}',
        track: dirty,
      ),
      'a_b_c-x_y',
    );
  });

  test('validates template literals and variables', () {
    expect(validateDownloadFileTemplate('{title}-{artist}').valid, isTrue);
    expect(validateDownloadFileTemplate('').valid, isFalse);
    expect(validateDownloadFileTemplate('hello').valid, isFalse);
    expect(validateDownloadFileTemplate('{title}/bad').valid, isFalse);
  });

  test('truncates on grapheme boundary and utf8 byte cap', () {
    final long = Track(
      providerId: 'x',
      id: 1,
      title: List.filled(100, '歌').join(),
    );
    final name = formatDownloadFileName(template: '{title}', track: long);
    expect(utf8.encode(name).length, lessThanOrEqualTo(200));
    expect(name.runes.length, 66);
  });
}
