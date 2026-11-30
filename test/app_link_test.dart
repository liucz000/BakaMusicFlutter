import 'package:baka_music/services/app_link.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('all launcher destinations have strict internal URIs', () {
    for (final target in AppLinkTarget.values) {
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
