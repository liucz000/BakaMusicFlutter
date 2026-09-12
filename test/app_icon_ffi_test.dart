import 'dart:io';

import 'package:baka_music/rust/wallpaper.dart';
import 'package:baka_music/ui/branding/app_icon_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:path/path.dart' as p;
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('real icon ABI crops, restores, repairs and prunes independently of wallpaper', () async {
    final root = await Directory.systemTemp.createTemp('baka-icon-ffi-');
    addTearDown(() => root.delete(recursive: true));
    var support = Directory(p.join(root.path, 'first-container'));
    final icons = NativeAppIconStore(supportDirectory: () async => support);
    final wallpapers = NativeWallpaperStore(
      supportDirectory: () async => support,
    );
    final source = File(p.join(root.path, '头像 #夏日 (1).png'));
    final input = img.Image(width: 32, height: 16, numChannels: 4);
    img.fill(input, color: img.ColorRgba8(130, 50, 170, 180));
    final original = img.encodePng(input);
    await source.writeAsBytes(original);
    final wallpaper = await wallpapers.importImage(source.path);
    final icon = await icons.importImage(source.path);
    expect(AppIconState.validAsset(icon), isTrue);
    final path = (await icons.resolve(icon))!;
    final decoded = img.decodePng(await File(path).readAsBytes())!;
    expect((decoded.width, decoded.height), (512, 512));
    expect(decoded.getPixel(0, 0).a, 180);
    expect(await source.readAsBytes(), original);
    await File(path).writeAsString('damaged');
    expect(await icons.importImage(source.path), icon);
    expect(img.decodePng(await File(path).readAsBytes()), isNotNull);
    support = await support.rename(p.join(root.path, 'renewed-container'));
    expect(
      await icons.resolve(icon),
      p.join(support.path, 'startup-logos', icon),
    );
    await source.delete();
    expect(await icons.resolve(icon), isNotNull);
    for (final invalid in ['../original.png', wallpaper, '$icon\n']) {
      await expectLater(
        icons.resolve(invalid),
        throwsA(isA<WallpaperException>()),
      );
      await expectLater(
        icons.prune(invalid),
        throwsA(isA<WallpaperException>()),
      );
    }
    await icons.prune(null);
    expect(await icons.resolve(icon), isNull);
    expect(await wallpapers.resolve(wallpaper), isNotNull);
  });

  test('two native icon destinations retain independent copies even for identical images', () async {
    final root = await Directory.systemTemp.createTemp(
      'baka-icon-independent-',
    );
    addTearDown(() => root.delete(recursive: true));
    final startup = NativeAppIconStore(supportDirectory: () async => root);
    final desktop = NativeAppIconStore(
      supportDirectory: () async => root,
      desktop: true,
    );
    final photo = File(p.join(root.path, 'photo.png'));
    await photo.writeAsBytes(img.encodePng(img.Image(width: 8, height: 8)));
    final a = await startup.importImage(photo.path);
    final b = await desktop.importImage((await startup.resolve(a))!);
    expect(a, b);
    expect(await startup.resolve(a), isNot(await desktop.resolve(b)));
    await startup.prune(null);
    expect(await desktop.resolve(b), isNotNull);
    await photo.delete();
    expect(
      img.decodePng(await File((await desktop.resolve(b))!).readAsBytes()),
      isNotNull,
    );
  });

  test('real settings export uses the normalized copy; corrupt imports preserve it', () async {
    final root = await Directory.systemTemp.createTemp('baka-icon-settings-');
    addTearDown(() => root.delete(recursive: true));
    final store = NativeAppIconStore(supportDirectory: () async => root);
    final settings = AppIconSettings(store: store);
    addTearDown(settings.dispose);
    final source = File(p.join(root.path, 'input.png'));
    await source.writeAsBytes(img.encodePng(img.Image(width: 8, height: 16)));
    await settings.importImage(source.path);
    final previous = settings.value;
    await source.writeAsString('broken');
    await expectLater(
      settings.importImage(source.path),
      throwsA(isA<WallpaperException>()),
    );
    expect(settings.value, same(previous));
    expect(img.decodePng(await settings.desktopImageBytes())!.width, 512);
    await File(previous.imagePath!).open(mode: FileMode.write).then((f) async {
      await f.truncate(2 * 1024 * 1024 + 1);
      await f.close();
    });
    await expectLater(
      settings.desktopImageBytes(),
      throwsA(isA<WallpaperException>()),
    );
    await settings.reset();
    expect(await File(previous.imagePath!).exists(), isFalse);
    expect(await source.readAsString(), 'broken');
  });
}
