import 'package:baka_music/services/app_link.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:baka_music/services/plugin_discovery.dart';

void main() {
  test('search provider identity requires the online workspace', () {
    expect(
      const AppLink(
        target: AppLinkTarget.search,
        providerId: 'org.example.catalog',
      ).requiresOnline,
      isTrue,
    );
    expect(const AppLink(target: AppLinkTarget.search).requiresOnline, isFalse);
  });

  test(
    'chart presentation preserves canonical chart reference and typed ID',
    () {
      final entity = MusicEntity(
        providerId: 'test.chart',
        kind: SearchKind.sheet,
        raw: {
          'id': 7,
          'kind': 'chart',
          'type': 'chart',
          'opaque': {'token': 'saved'},
        },
      );
      expect(entity.toPluginJson(), {
        'providerId': 'test.chart',
        'kind': 'chart',
        'id': 7,
        'type': 'chart',
        'opaque': {'token': 'saved'},
      });
      expect(
        () => MusicEntity(
          providerId: 'test.chart',
          kind: SearchKind.sheet,
          raw: {'id': 7, 'kind': 'album', 'type': 'chart'},
        ).toPluginJson(),
        throwsFormatException,
      );
    },
  );

  test('all launcher destinations have strict internal URIs', () {
    for (final target in AppLinkTarget.values.where(
      (t) => t != AppLinkTarget.entity && t != AppLinkTarget.link,
    )) {
      expect(AppLink.parse('bakamusic://${target.name}')?.target, target);
    }
  });
  test(
    'public search parameters and arbitrary navigation are not shortcuts',
    () {
      for (final value in [
        'https://search',
        'bakamusic://unknown',
        'bakamusic://search/path',
        'bakamusic://search?keyword=music',
        'bakamusic://search?',
        'bakamusic://search#fragment',
        'bakamusic://user@search',
        'bakamusic://search:123',
        'not a uri',
      ]) {
        expect(AppLink.parse(value), isNull, reason: value);
      }
    },
  );
}
