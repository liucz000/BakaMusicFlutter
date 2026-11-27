import 'package:baka_music/plugins/plugin_binding_policy.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('only exact public package IDs and matching protocols can bind', () {
    bool eligible(String id, String source, {bool prepare = true}) =>
        supportsPublicResolverBinding(
          providerId: id,
          sourceId: source,
          capabilities: [if (prepare) 'media.prepare', 'media.resolve'],
        );
    for (final platform in ['wy', 'qq', 'kg', 'kw', 'mg']) {
      expect(eligible('cc.baka.$platform', '$platform.v1'), isTrue);
      expect(
        eligible('cc.baka.$platform', '$platform.v1', prepare: false),
        isFalse,
      );
    }
    for (final platform in ['am', 'bilibili']) {
      expect(eligible('cc.baka.$platform', '$platform.v1'), isFalse);
    }
    for (final id in [
      'lyra.mesh.qq',
      'org.lyramesh.qq.l2',
      'org.bakamusic.qq',
      'cc.baka.qq.other',
      'cc.baka.fake',
      'cc.baka.qq-copy',
    ]) {
      expect(eligible(id, 'qq.v1'), isFalse);
    }
    expect(eligible('cc.baka.qq', 'kg.v1'), isFalse);
  });
}
