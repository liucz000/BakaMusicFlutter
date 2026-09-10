import 'package:flutter_test/flutter_test.dart';
import 'package:baka_music/services/plugin_discovery.dart';

void main() {
  test('album creator highlights are removed for display only', () {
    final raw = <String, dynamic>{'id': 1, 'artist': '<em>歌手甲</em>'};
    final entity = MusicEntity(
      platform: '酷狗音乐',
      kind: SearchKind.album,
      raw: raw,
    );
    expect(entity.subtitle, '歌手甲');
    expect(entity.raw['artist'], '<em>歌手甲</em>');
    expect(
      entity.merged({'artist': '<EM class="hit">歌</EM>手甲'}).subtitle,
      '歌手甲',
    );
    expect(
      entity.merged({
        'artist': {'name': '<em>歌手甲</em>'},
      }).subtitle,
      '歌手甲',
    );
    expect(
      entity.merged({
        'artist': [
          {'name': '<em>歌手甲</em>'},
          'A < B',
        ],
      }).subtitle,
      '歌手甲 / A < B',
    );
    expect(entity.merged({'artist': '普通作者'}).subtitle, '普通作者');
  });
}
