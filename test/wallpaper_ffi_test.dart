import 'dart:io';

import 'package:baka_music/rust/wallpaper.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'real worker-isolate FFI imports an independent copy, resolves and retires',
    () async {
      final temp = await Directory.systemTemp.createTemp('baka-wallpaper-ffi-');
      addTearDown(() => temp.delete(recursive: true));
      var support = Directory(p.join(temp.path, 'first-container'));
      final store = NativeWallpaperStore(supportDirectory: () async => support);
      final source = File(p.join(temp.path, '照片 #夏日 (1).png'));
      final image = img.Image(width: 64, height: 32);
      img.fill(image, color: img.ColorRgb8(130, 50, 170));
      final original = img.encodePng(image);
      await source.writeAsBytes(original);
      final asset = await store.importImage(source.path);
      expect(asset, matches(r'^wallpaper-[a-f0-9]{64}\.png$'));
      final path = (await store.resolve(asset))!;
      expect(p.isWithin(support.path, path), isTrue);
      expect(await source.readAsBytes(), original);
      expect(img.decodePng(await File(path).readAsBytes())!.width, 64);

      final relocated = await support.rename(
        p.join(temp.path, 'renewed-container'),
      );
      support = relocated;
      expect(
        await store.resolve(asset),
        p.join(support.path, 'wallpapers', asset),
      );
      await source.delete();
      expect(await File((await store.resolve(asset))!).exists(), isTrue);
      await store.prune(asset);
      expect(await store.resolve(asset), isNotNull);
      await store.prune(null);
      expect(await store.resolve(asset), isNull);
    },
  );

  test('real native errors cross the ABI and never replace an existing valid image', () async {
    final temp = await Directory.systemTemp.createTemp(
      'baka-wallpaper-errors-',
    );
    addTearDown(() => temp.delete(recursive: true));
    final store = NativeWallpaperStore(supportDirectory: () async => temp);
    final valid = File(p.join(temp.path, 'valid.png'));
    await valid.writeAsBytes(img.encodePng(img.Image(width: 8, height: 8)));
    final asset = await store.importImage(valid.path);
    final corrupt = File(p.join(temp.path, 'corrupt.png'));
    await corrupt.writeAsString('not an image');
    await expectLater(
      store.importImage(corrupt.path),
      throwsA(
        isA<WallpaperException>().having(
          (error) => error.code,
          'code',
          'wallpaper_format',
        ),
      ),
    );
    final large = await File(p.join(temp.path, 'large.png'))
        .open(mode: FileMode.write);
    await large.truncate(20 * 1024 * 1024 + 1);
    await large.close();
    await expectLater(
      store.importImage(p.join(temp.path, 'large.png')),
      throwsA(
        isA<WallpaperException>().having(
          (error) => error.code,
          'code',
          'wallpaper_size',
        ),
      ),
    );
    await expectLater(
      store.resolve('../valid.png'),
      throwsA(isA<WallpaperException>()),
    );
    await expectLater(
      store.prune('../valid.png'),
      throwsA(isA<WallpaperException>()),
    );
    expect(await store.resolve(asset), isNotNull);
    expect(await valid.exists(), isTrue);
    final entries = await Directory(p.join(temp.path, 'wallpapers'))
        .list()
        .toList();
    expect(entries.length, 1, reason: 'no partial imports published');
  });
}
