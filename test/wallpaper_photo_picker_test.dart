import 'package:baka_music/ui/wallpaper/wallpaper_photo_picker.dart';
import 'package:baka_music/ui/wallpaper/wallpaper_settings.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image_picker_platform_interface/image_picker_platform_interface.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'wallpaper_settings_test.dart' show MemoryWallpaperStore;

class PhotoPlatform extends ImagePickerPlatform {
  ImageSource? source;
  ImagePickerOptions? options;
  XFile? result;
  LostDataResponse lost = LostDataResponse.empty();
  @override
  Future<XFile?> getImageFromSource({
    required ImageSource source,
    ImagePickerOptions options = const ImagePickerOptions(),
  }) async {
    this.source = source;
    this.options = options;
    return result;
  }

  @override
  Future<LostDataResponse> getLostData() async => lost;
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
    test(
      '$target opens photo library without full metadata; cancellation is null',
      () async {
        debugDefaultTargetPlatformOverride = target;
        expect(await WallpaperPhotoPicker.pick(), isNull);
        expect(platform.source, ImageSource.gallery);
        expect(platform.options!.requestFullMetadata, isFalse);
        platform.result = XFile('selected-photo.jpg');
        expect(await WallpaperPhotoPicker.pick(), 'selected-photo.jpg');
      },
    );
  }
  test('Android recovered photo goes through wallpaper storage; errors retain saved state', () async {
    debugDefaultTargetPlatformOverride = TargetPlatform.android;
    final store = MemoryWallpaperStore();
    final settings = WallpaperSettings(store: store);
    addTearDown(settings.dispose);
    await WallpaperPhotoPicker.recoverLostSelection(settings: settings);
    expect(store.imports, 0);
    platform.lost = LostDataResponse(
      files: [XFile('recovered.jpg')],
      type: RetrieveType.image,
    );
    await WallpaperPhotoPicker.recoverLostSelection(settings: settings);
    expect(store.imports, 1);
    final previous = settings.value;
    platform.lost = LostDataResponse(
      exception: PlatformException(code: 'picker_error'),
    );
    await expectLater(
      WallpaperPhotoPicker.recoverLostSelection(settings: settings),
      throwsA(isA<PlatformException>()),
    );
    expect(settings.value, same(previous));
  });
}
