import 'package:baka_music/plugins/plugin_binding_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('all direct public series with prepare can bind declared protocols', () {
    bool eligible(String id, String source, {bool prepare = true}) =>
        supportsPublicResolverBinding(
          providerId: id,
          sourceId: source,
          capabilities: [if (prepare) 'media.prepare', 'media.resolve'],
        );
    for (final platform in [
      'wy',
      'qq',
      'kg',
      'kw',
      'mg',
      'am',
      'bilibili',
      'soda',
    ]) {
      expect(eligible('cc.baka.$platform', '$platform.v1'), isTrue);
      expect(
        eligible('cc.baka.$platform', '$platform.v1', prepare: false),
        isFalse,
      );
    }
    for (final id in [
      'lyra.mesh.qq',
      'org.lyramesh.qq.l2',
      'org.bakamusic.qq',
      'cc.baka.qq.other',
      'cc.baka.',
      'cc.baka.1qq',
      'cc.baka.QQ',
    ]) {
      expect(eligible(id, 'qq.v1'), isFalse);
    }
    // Package family and source protocol are independent V2 identities.
    expect(eligible('cc.baka.soda', 'soda.media.v2'), isTrue);
  });
}
