import 'dart:async';
import 'dart:convert';

import 'package:baka_music/rust/wallpaper.dart';
import 'package:baka_music/ui/branding/app_icon_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'app_icon_test_support.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  setUp(() => SharedPreferences.setMockInitialValues({}));

  test(
    'imports a relative icon identity and restores after container relocation',
    () async {
      final store = MemoryAppIconStore();
      final settings = AppIconSettings(store: store);
      addTearDown(settings.dispose);
      await settings.importImage('first');
      final saved = (await SharedPreferences.getInstance()).getString(
        AppIconSettings.startupPreferenceKey,
      )!;
      expect(jsonDecode(saved), {'asset': iconAssetA});
      expect(saved, isNot(contains('current-container')));
      store.files[iconAssetA] = '/renewed-container/app-icons/$iconAssetA';
      final restored = AppIconSettings(store: store);
      addTearDown(restored.dispose);
      await restored.restore();
      expect(restored.value.asset, iconAssetA);
      expect(restored.value.imagePath, contains('renewed-container'));
      expect(restored.value.missing, isFalse);
    },
  );

  test(
    'failed import, resolve, preference write and reset retain saved logo',
    () async {
      var canWrite = true;
      final store = MemoryAppIconStore();
      final settings = AppIconSettings(
        store: store,
        writePreference: (_) async => canWrite,
      );
      addTearDown(settings.dispose);
      await settings.importImage('first');
      final previous = settings.value;
      store.importError = const WallpaperException('wallpaper_decode');
      await expectLater(
        settings.importImage('second'),
        throwsA(isA<WallpaperException>()),
      );
      store.importError = null;
      store.failResolve = true;
      await expectLater(
        settings.importImage('second'),
        throwsA(isA<WallpaperException>()),
      );
      store.failResolve = false;
      canWrite = false;
      await expectLater(
        settings.importImage('second'),
        throwsA(isA<WallpaperException>()),
      );
      await expectLater(settings.reset(), throwsA(isA<WallpaperException>()));
      expect(settings.value, same(previous));
      expect(store.files.keys, [iconAssetA]);
      canWrite = true;
      await settings.reset();
      expect(settings.value.asset, isNull);
      expect(store.files, isEmpty);
    },
  );

  test(
    'missing native asset is retained for repair but uses default startup logo',
    () async {
      final store = MemoryAppIconStore();
      final settings = AppIconSettings(store: store);
      addTearDown(settings.dispose);
      await settings.importImage('first');
      store.files.clear();
      await settings.restore();
      expect(settings.value.asset, iconAssetA);
      expect(settings.value.imagePath, isNull);
      expect(settings.value.missing, isTrue);
      await expectLater(
        settings.desktopImageBytes(),
        throwsA(isA<WallpaperException>()),
      );
      await settings.reset();
      expect(settings.value.missing, isFalse);
    },
  );

  test('malformed preferences do not destroy a recoverable image', () async {
    final store = MemoryAppIconStore()..files[iconAssetA] = '/saved.png';
    final settings = AppIconSettings(store: store);
    addTearDown(settings.dispose);
    SharedPreferences.setMockInitialValues({
      AppIconSettings.startupPreferenceKey: '{invalid',
    });
    await settings.restore();
    expect(settings.value.asset, isNull);
    expect(store.files, contains(iconAssetA));
    expect(store.cleanups, isEmpty);
    for (final invalid in [
      '../image.png',
      '/private/image.png',
      '$iconAssetA\n',
      'wallpaper-${'a' * 64}.png',
      3,
    ]) {
      expect(AppIconState.validAsset(invalid), isFalse);
    }
    expect(AppIconState.validAsset(iconAssetA), isTrue);
  });

  test(
    'invalid asset records preserve recoverable images for both icon targets',
    () async {
      for (final target in AppIconTarget.values) {
        for (final record in [
          <String, Object?>{},
          {'asset': 3},
          {'asset': false},
          {'asset': <String>[]},
          {'asset': '../image.png'},
          {'asset': '$iconAssetA\n'},
          {'asset': 'wallpaper-${'a' * 64}.png'},
        ]) {
          final store = MemoryAppIconStore()..files[iconAssetA] = '/saved.png';
          final settings = AppIconSettings(target: target, store: store);
          addTearDown(settings.dispose);
          SharedPreferences.setMockInitialValues({
            settings.preferenceKey: jsonEncode(record),
          });
          await settings.restore();
          expect(settings.value.asset, isNull);
          expect(
            store.files,
            contains(iconAssetA),
            reason: '${target.name}: $record',
          );
          expect(store.cleanups, isEmpty);
        }
      }
    },
  );

  test(
    'explicit default records can retire stale copies for both targets',
    () async {
      for (final target in AppIconTarget.values) {
        final store = MemoryAppIconStore()..files[iconAssetA] = '/saved.png';
        final settings = AppIconSettings(target: target, store: store);
        addTearDown(settings.dispose);
        SharedPreferences.setMockInitialValues({
          settings.preferenceKey: jsonEncode({'asset': null}),
        });
        await settings.restore();
        expect(settings.value.asset, isNull);
        expect(settings.value.missing, isFalse);
        expect(store.files, isEmpty);
        expect(store.cleanups, [null]);
      }
    },
  );

  test(
    'serialized imports and reset never resurrect an earlier logo',
    () async {
      final gate = Completer<void>();
      final store = MemoryAppIconStore()..importGate = gate;
      final settings = AppIconSettings(store: store);
      addTearDown(settings.dispose);
      final first = settings.importImage('first');
      final second = settings.importImage('second');
      final reset = settings.reset();
      await Future<void>.delayed(Duration.zero);
      expect(store.imports, 1);
      gate.complete();
      await Future.wait([first, second, reset]);
      expect(settings.value.asset, isNull);
      expect(store.files, isEmpty);
      expect(store.cleanups, [iconAssetA, iconAssetB, null]);
    },
  );

  test('reimport refreshes the image stream and cleanup failure retries on restore', () async {
    final store = MemoryAppIconStore();
    final settings = AppIconSettings(store: store);
    addTearDown(settings.dispose);
    await settings.importImage('first');
    final revision = settings.value.revision;
    await settings.importImage('first');
    expect(settings.value.revision, greaterThan(revision));
    store.failCleanup = true;
    await settings.importImage('second');
    expect(settings.value.asset, iconAssetB);
    expect(store.files.length, 2);
    store.failCleanup = false;
    await settings.restore();
    expect(store.files.keys, [iconAssetB]);
  });

  test(
    'default desktop export is the bundled PNG and changes no preferences',
    () async {
      final settings = AppIconSettings(store: MemoryAppIconStore());
      addTearDown(settings.dispose);
      final bytes = await settings.desktopImageBytes();
      expect(bytes.take(8), [137, 80, 78, 71, 13, 10, 26, 10]);
      expect(
        (await SharedPreferences.getInstance()).containsKey(
          AppIconSettings.startupPreferenceKey,
        ),
        isFalse,
      );
    },
  );

  test(
    'desktop and startup preferences, replacement and reset are independent',
    () async {
      final startupStore = MemoryAppIconStore();
      final desktopStore = MemoryAppIconStore();
      final startup = AppIconSettings(store: startupStore);
      final desktop = AppIconSettings(
        target: AppIconTarget.desktop,
        store: desktopStore,
      );
      addTearDown(startup.dispose);
      addTearDown(desktop.dispose);
      await desktop.importImage('second');
      expect(startup.value.asset, isNull);
      final prefs = await SharedPreferences.getInstance();
      expect(prefs.containsKey(AppIconSettings.startupPreferenceKey), isFalse);
      await startup.importImage('first');
      expect(startup.value.asset, iconAssetA);
      expect(desktop.value.asset, iconAssetB);
      final restoredDesktop = AppIconSettings(
        target: AppIconTarget.desktop,
        store: desktopStore,
      );
      addTearDown(restoredDesktop.dispose);
      await restoredDesktop.restore();
      expect(restoredDesktop.value.asset, iconAssetB);
      await startup.reset();
      expect(desktop.value.asset, iconAssetB);
      expect(desktopStore.files, contains(iconAssetB));
      expect(
        jsonDecode(
          prefs.getString(AppIconSettings.desktopPreferenceKey)!,
        )['asset'],
        iconAssetB,
      );
      await startup.importImage('first');
      await desktop.reset();
      expect(startup.value.asset, iconAssetA);
      expect(startupStore.files, contains(iconAssetA));
    },
  );
}
