// Flowing 背景管线测试：真封面字节 → 完整管线 → 合法 RGBA buffer。
// 需要网络（拉真实封面）。

import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';

import 'package:baka_music/player/flowing_background.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test('pipeline turns real cover bytes into a 600x600 rgba buffer', () async {
    const url =
        'https://img4.kuwo.cn/star/albumcover/1080/s4s61/37/4021488843.jpg';
    // flutter_test 会全局劫持 HttpClient；新 isolate 里的原生 IO 不受影响。
    final bytes = await Isolate.run(() async {
      final client = HttpClient();
      try {
        final request = await client.getUrl(Uri.parse(url));
        final response = await request.close();
        if (response.statusCode != 200) {
          throw StateError('HTTP ${response.statusCode}');
        }
        final builder = BytesBuilder();
        await for (final chunk in response) {
          builder.add(chunk);
        }
        return builder.takeBytes();
      } finally {
        client.close();
      }
    });
    expect(bytes, isNotEmpty);

    final result = await Isolate.run(() => processFlowingBackground(bytes));
    expect(result.width, 600);
    expect(result.height, 600);
    expect(result.pixels.length, 600 * 600 * 4);
    expect(result.accentArgb >>> 24, 0xff);
    // 不是全黑/全白（管线产物应有色彩变化）
    final sample = result.pixels.sublist(300 * 600 * 4, 300 * 600 * 4 + 1200);
    final unique = sample.toSet().length;
    expect(
      unique,
      greaterThan(10),
      reason: 'background should have color variance',
    );
  }, timeout: const Timeout(Duration(minutes: 2)));
}
