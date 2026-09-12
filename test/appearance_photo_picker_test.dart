import 'dart:async';

import 'package:baka_music/ui/appearance_photo_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

class PhotoPlatform extends ImagePickerPlatform {
  ImageSource? source;
  ImagePickerOptions? options;
  XFile? result;
  Object? error;
  Object? purposeAtOpen;
  Completer<void>? gate;
  LostDataResponse lost = LostDataResponse.empty();
  int recoveries = 0;

  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    this.source = source;
    this.options = options;
    purposeAtOpen = (await SharedPreferences.getInstance()).get(
      AppearancePhotoPicker.pendingKey,
    );
    await gate?.future;
    if (error != null) throw error!;
    return result;
  }

  @override
  Future<LostDataResponse> getLostData() async {
    recoveries++;
    return lost;
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late ImagePickerPlatform original;
  late PhotoPlatform platform;
  setUp(() {
    original = ImagePickerPlatform.instance;
    platform = PhotoPlatform();
    ImagePickerPlatform.instance = platform;
    SharedPreferences.setMockInitialValues({});
  });
  tearDown(() {
    ImagePickerPlatform.instance = original;
    debugDefaultTargetPlatformOverride = null;
  });

  for (final target in [TargetPlatform.android, TargetPlatform.iOS]) {
    for (final purpose in AppearancePhotoPurpose.values) {
      test(
        '$target $purpose uses system Photos without full metadata and cancel is a no-op',
        () async {
          debugDefaultTargetPlatformOverride = target;
          final imported = <String>[];
          expect(
            await AppearancePhotoPicker.choose(
              purpose: purpose,
              importImage: (path) async => imported.add(path),
            ),
            isFalse,
          );
          expect(imported, isEmpty);
          expect(platform.source, ImageSource.gallery);
          expect(platform.options!.requestFullMetadata, isFalse);
          expect(
            platform.purposeAtOpen,
            target == TargetPlatform.android ? purpose.name : isNull,
          );
          platform.result = XFile('photo.jpg');
          expect(
            await AppearancePhotoPicker.choose(
              purpose: purpose,
              importImage: (path) async => imported.add(path),
            ),
            isTrue,
          );
          expect(imported, ['photo.jpg']);
          expect(
            (await SharedPreferences.getInstance()).containsKey(
              AppearancePhotoPicker.pendingKey,
            ),
            isFalse,
          );
        },
      );
    }
  }

  test('Android restores to the owning feature only; stale data is not a wallpaper', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final wallpapers = <String>[];
    final icons = <String>[];
    final desktopIcons = <String>[];
    platform.lost = LostDataResponse(
      files: [XFile('recovered.jpg')],
      type: RetrieveType.image,
    );
    Future<void> recover() => AppearancePhotoPicker.recover(
      importWallpaper: (path) async => wallpapers.add(path),
      importStartupLogo: (path) async => icons.add(path),
      importDesktopIcon: (path) async => desktopIcons.add(path),
    );
    await recover();
    expect(wallpapers, isEmpty);
    expect(icons, isEmpty);
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(AppearancePhotoPicker.pendingKey, 'startupLogo');
    await recover();
    expect(icons, ['recovered.jpg']);
    expect(wallpapers, isEmpty);
    expect(prefs.containsKey(AppearancePhotoPicker.pendingKey), isFalse);
    await prefs.setString(AppearancePhotoPicker.pendingKey, 'wallpaper');
    await recover();
    expect(wallpapers, ['recovered.jpg']);
    expect(icons, hasLength(1));
    expect(desktopIcons, isEmpty);
    await prefs.setString(AppearancePhotoPicker.pendingKey, 'desktopIcon');
    await recover();
    expect(desktopIcons, ['recovered.jpg']);
    expect(icons, hasLength(1));
    expect(wallpapers, hasLength(1));
    await prefs.setString(AppearancePhotoPicker.pendingKey, 'futureKind');
    await recover();
    expect(wallpapers, hasLength(1));
    expect(icons, hasLength(1));
  });

  test('picker/import failure clears pending purpose and permits another selection', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    platform.error = PlatformException(code: 'picker_error');
    Future<bool> choose(Future<void> Function(String) importer) =>
        AppearancePhotoPicker.choose(
          purpose: AppearancePhotoPurpose.startupLogo,
          importImage: importer,
        );
    await expectLater(
      choose((_) async => fail('must not import')),
      throwsA(isA<PlatformException>()),
    );
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.containsKey(AppearancePhotoPicker.pendingKey), isFalse);
    platform.error = null;
    platform.result = XFile('selected.png');
    await expectLater(
      choose((_) async => throw StateError('save failed')),
      throwsStateError,
    );
    expect(prefs.containsKey(AppearancePhotoPicker.pendingKey), isFalse);
    expect(await choose((_) async {}), isTrue);
  });

  test(
    'recovered errors leave both features untouched and clear the marker',
    () async {
      debugDefaultTargetPlatformOverride = TargetPlatform.android;
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(AppearancePhotoPicker.pendingKey, 'startupLogo');
      platform.lost = LostDataResponse(
        exception: PlatformException(code: 'picker_error'),
      );
      await expectLater(
        AppearancePhotoPicker.recover(
          importWallpaper: (_) async => fail('wrong feature'),
          importStartupLogo: (_) async => fail('no image to import'),
          importDesktopIcon: (_) async => fail('wrong feature'),
        ),
        throwsA(isA<PlatformException>()),
      );
      expect(prefs.containsKey(AppearancePhotoPicker.pendingKey), isFalse);
      debugDefaultTargetPlatformOverride = TargetPlatform.iOS;
      await AppearancePhotoPicker.recover(
        importWallpaper: (_) async {},
        importStartupLogo: (_) async {},
        importDesktopIcon: (_) async {},
      );
      expect(platform.recoveries, 1);
    },
  );

  test('another feature is blocked until pick and import finish, preserving ownership', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final gate = Completer<void>();
    platform.result = XFile('selected.png');
    final selection = AppearancePhotoPicker.choose(
      purpose: AppearancePhotoPurpose.startupLogo,
      importImage: (_) => gate.future,
    );
    await Future<void>.delayed(Duration.zero);
    await expectLater(
      AppearancePhotoPicker.choose(
        purpose: AppearancePhotoPurpose.wallpaper,
        importImage: (_) async {},
      ),
      throwsA(isA<PlatformException>()),
    );
    final prefs = await SharedPreferences.getInstance();
    expect(prefs.getString(AppearancePhotoPicker.pendingKey), 'startupLogo');
    gate.complete();
    expect(await selection, isTrue);
    expect(prefs.containsKey(AppearancePhotoPicker.pendingKey), isFalse);
  });
}
