import 'dart:convert';

import 'package:baka_music/rust/bridge.dart';
import 'package:baka_music/services/app_link.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUpAll(() async {
    SharedPreferences.setMockInitialValues({});
    await RustBridge.ensure({});
  });

  test(
    'public search crosses the real native boundary with encoded text',
    () async {
      final link = await AppLink.decode(
        Uri(
          scheme: 'bakamusic',
          host: 'search',
          queryParameters: {
            'providerId': 'org.example.catalog',
            'type': '专辑',
            'keyword': '雪 & + 007',
          },
        ).toString(),
      );
      expect(link?.target, AppLinkTarget.search);
      expect(link?.providerId, 'org.example.catalog');
      expect(link?.kind, 'album');
      expect(link?.keyword, '雪 & + 007');
      expect(link?.requiresOnline, isTrue);
    },
  );

  test('entity preview keeps numeric and string identities distinct', () async {
    for (final id in <Object>['007', '7', 7]) {
      final link = await AppLink.decode(
        Uri(
          scheme: 'bakamusic',
          host: 'entity',
          queryParameters: {
            'ref': jsonEncode({
              'providerId': 'org.example.catalog',
              'kind': 'chart',
              'id': id,
            }),
            'data': jsonEncode({
              'title': 'Chart & songs',
              'providerData': {'resource': 'opaque+7'},
            }),
          },
        ).toString(),
      );
      expect(link?.entity?['id'], id);
      expect(link?.entity?['kind'], 'chart');
      expect(link?.entity?['type'], 'chart');
      expect(link?.entity?['providerData'], {'resource': 'opaque+7'});
    }
  });

  test(
    'native admission rejects ambiguous and identity overriding input',
    () async {
      for (final uri in [
        'bakamusic://search?keyword=a&keyword=b',
        'bakamusic://search?platform=org.example.catalog',
        'bakamusic://search?providerId=Apple%20Music',
        'bakamusic://search?providerId=org.example.catalog&platform=org.example.catalog',
        'bakamusic://search?providerId=org.example.catalog&providerId=org.example.other',
        'bakamusic://search?type=unknown',
        'bakamusic://search?keyword=%FF',
        Uri(
          scheme: 'bakamusic',
          host: 'entity',
          queryParameters: {
            'ref': jsonEncode({
              'providerId': 'org.example.catalog',
              'kind': 'music',
              'id': 7,
            }),
            'data': jsonEncode({'id': '7'}),
          },
        ).toString(),
      ]) {
        await expectLater(AppLink.decode(uri), throwsA(anything), reason: uri);
      }
      expect(await AppLink.decode('https://example.invalid'), isNull);
    },
  );
}
