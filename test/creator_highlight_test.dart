import 'package:flutter_test/flutter_test.dart';
import 'package:baka_music/services/plugin_discovery.dart';

void main() {
  test('album creator highlights are removed for display only', () {
    final raw = <String, dynamic>{'id': 1, 'artist': '<em>测试歌手</em>'};
    final entity = MusicEntity(
      providerId: '酷狗音乐',
      kind: SearchKind.album,
      raw: raw,
    );
    expect(entity.subtitle, '测试歌手');
    expect(entity.raw['artist'], '<em>测试歌手</em>');
    expect(
      entity.merged({'artist': '<EM class="hit">测试</EM>歌手'}).subtitle,
      '测试歌手',
    );
    expect(
      entity.merged({
        'artist': {'name': '<em>测试歌手</em>'},
      }).subtitle,
      '测试歌手',
    );
    expect(
      entity.merged({
        'artist': [
          {'name': '<em>测试歌手</em>'},
          'A < B',
        ],
      }).subtitle,
      '测试歌手 / A < B',
    );
    expect(entity.merged({'artist': '普通作者'}).subtitle, '普通作者');
  });
}
