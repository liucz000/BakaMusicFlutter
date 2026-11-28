import 'package:baka_music/services/plugin_discovery.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  MusicEntity entity(
    Map<String, dynamic> raw, {
    SearchKind kind = SearchKind.album,
  }) => MusicEntity(providerId: '平台', kind: kind, raw: raw);

  test('album search displays provider date without changing metadata', () {
    final raw = {'artist': '<em>歌手</em>', 'date': ' 2026-09-11 '};
    final album = entity(
      DiscoveryResult.parse({
        'items': [raw],
        'nextCursor': null,
      }).items.single,
    );
    expect(album.searchSubtitle, '歌手 · 2026-09-11');
    expect(album.subtitle, '歌手');
    expect(album.raw['date'], ' 2026-09-11 ');
    expect(
      entity({'artist': '歌手', 'date': '2026'}).searchSubtitle,
      '歌手 · 2026',
    );
  });

  test('absent, blank and malformed dates leave subtitle unchanged', () {
    for (final date in [null, '', '   ', 123, {}, []]) {
      expect(entity({'artist': '歌手', 'date': date}).searchSubtitle, '歌手');
    }
    expect(entity({'artist': '歌手'}).searchSubtitle, '歌手');
    expect(
      entity({'artist': '', 'date': '2026-09-11'}).searchSubtitle,
      '2026-09-11',
    );
    expect(entity({'date': '2026-09-11'}).searchSubtitle, '音乐插件 · 2026-09-11');
  });

  test('other search kinds do not display album dates', () {
    for (final kind in [
      SearchKind.music,
      SearchKind.artist,
      SearchKind.sheet,
    ]) {
      expect(
        entity({
          'artist': '歌手',
          'date': '2026-09-11',
        }, kind: kind).searchSubtitle,
        '歌手',
      );
    }
  });
}
