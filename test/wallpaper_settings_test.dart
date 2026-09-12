import 'dart:async';
import 'dart:convert';

import 'package:baka_music/rust/wallpaper.dart';
import 'package:baka_music/ui/wallpaper/wallpaper_settings.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:shared_preferences/shared_preferences.dart';

final assetA = 'wallpaper-${'a' * 64}.png';
final assetB = 'wallpaper-${'b' * 64}.png';

class MemoryWallpaperStore implements WallpaperStore {
  final files = <String, String>{};
  final cleanups = <String?>[];
  int imports = 0;
  Object? importError;
  bool failCleanup = false;
  bool failResolve = false;
  Completer<void>? importGate;
  String? imagePath;

  @override
  Future<String> importImage(String source) async {
    imports++;
    await importGate?.future;
    if (importError != null) throw importError!;
    final asset = source == 'second' ? assetB : assetA;
    files[asset] = imagePath ?? '/current-container/wallpapers/$asset';
    return asset;
  }

  @override
  Future<String?> resolve(String asset) async {
    if (failResolve) throw const WallpaperException('wallpaper_io');
    return files[asset];
  }

  @override
  Future<void> prune(String? keep) async {
    cleanups.add(keep);
    if (failCleanup) throw const WallpaperException('wallpaper_io');
    files.removeWhere((asset, _) => asset != keep);
  }
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  setUp(() => SharedPreferences.setMockInitialValues({}));

  test('normalizes malformed preferences and rejects non-owned paths', () {
    for (final invalid in [
      '../wallpaper.png',
      '/private/old-container/photo.png',
      r'C:\photos\a.png',
      '$assetA\n',
      'wallpaper-short.png',
      12,
      null,
    ]) {
      final options = WallpaperOptions.fromJson({
        'asset': invalid,
        'enabled': true,
        'fit': 'future-fit',
        'blur': double.nan,
        'scrim': double.infinity,
      });
      expect(options.asset, isNull);
      expect(options.enabled, isFalse);
      expect(options.blur, 8);
      expect(options.scrim, .72);
      expect(options.fit, WallpaperFit.cover);
    }
    final clamped = WallpaperOptions.fromJson({
      'asset': assetA,
      'enabled': true,
      'blur': 999,
      'scrim': -3,
    });
    expect(clamped.enabled, isTrue);
    expect(clamped.blur, WallpaperOptions.maxBlur);
    expect(clamped.scrim, WallpaperOptions.minScrim);
  });

  test('imports, adjusts, persists relative identity and restores', () async {
    final store = MemoryWallpaperStore();
    final settings = WallpaperSettings(store: store);
    addTearDown(settings.dispose);
    await settings.importImage('first');
    expect(settings.value.active, isTrue);
    await settings.adjust(blur: 18, scrim: .8, fit: WallpaperFit.contain);
    final prefs = await SharedPreferences.getInstance();
    final saved = prefs.getString(WallpaperSettings.preferenceKey)!;
    expect(saved, isNot(contains('current-container')));
    expect(jsonDecode(saved)['asset'], assetA);

    store.files[assetA] = '/renewed-container/wallpapers/$assetA';
    final restored = WallpaperSettings(store: store);
    addTearDown(restored.dispose);
    await restored.restore();
    expect(restored.value.active, isTrue);
    expect(restored.value.imagePath, contains('renewed-container'));
    expect(restored.value.options.toJson(), settings.value.options.toJson());
  });

  test('disable retains the copy and adjustments; remove retires it', () async {
    final store = MemoryWallpaperStore();
    final settings = WallpaperSettings(store: store);
    addTearDown(settings.dispose);
    await settings.importImage('first');
    await settings.adjust(enabled: false, blur: 16);
    expect(settings.value.active, isFalse);
    expect(store.files, contains(assetA));
    final restored = WallpaperSettings(store: store);
    addTearDown(restored.dispose);
    await restored.restore();
    expect(restored.value.active, isFalse);
    expect(restored.value.options.blur, 16);
    await restored.adjust(enabled: true);
    expect(restored.value.active, isTrue);
    await restored.remove();
    expect(restored.value.options.asset, isNull);
    expect(restored.value.imagePath, isNull);
    expect(store.files, isEmpty);
    await expectLater(
      restored.adjust(enabled: true),
      throwsA(isA<WallpaperException>()),
    );
  });

  test(
    'failed import and failed save preserve the previous wallpaper',
    () async {
      final store = MemoryWallpaperStore();
      var canWrite = true;
      final settings = WallpaperSettings(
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
      expect(settings.value, same(previous));
      expect(store.files.keys, [assetA]);

      store.importError = null;
      canWrite = false;
      await expectLater(
        settings.importImage('second'),
        throwsA(isA<WallpaperException>()),
      );
      expect(settings.value, same(previous));
      expect(store.files.keys, [
        assetA,
      ], reason: 'uncommitted replacement is retired');
      await expectLater(settings.remove(), throwsA(isA<WallpaperException>()));
      expect(settings.value, same(previous));
      expect(store.files.keys, [assetA]);

      canWrite = true;
      await settings.adjust(blur: 12);
      expect(
        settings.value.options.blur,
        12,
        reason: 'failure did not poison queue',
      );
      await settings.importImage('second');
      expect(store.files.keys, [assetB]);
    },
  );

  test(
    'serializes slow import, adjustment and remove without resurrecting images',
    () async {
      final gate = Completer<void>();
      final store = MemoryWallpaperStore()..importGate = gate;
      final saved = <Map<String, dynamic>>[];
      final settings = WallpaperSettings(
        store: store,
        writePreference: (value) async {
          saved.add(jsonDecode(value) as Map<String, dynamic>);
          return true;
        },
      );
      addTearDown(settings.dispose);
      final first = settings.importImage('first');
      final second = settings.adjust(blur: 20);
      final third = settings.remove();
      await Future<void>.delayed(Duration.zero);
      expect(settings.value.active, isFalse);
      expect(saved, isEmpty);
      gate.complete();
      await Future.wait([first, second, third]);
      expect(saved.map((value) => value['asset']), [assetA, assetA, null]);
      expect(saved[1]['blur'], 20);
      expect(settings.value.options.blur, 20);
      expect(settings.value.active, isFalse);
      expect(store.files, isEmpty);
    },
  );

  test(
    'cleanup failure does not undo success and is retried on restore',
    () async {
      final store = MemoryWallpaperStore();
      final settings = WallpaperSettings(store: store);
      addTearDown(settings.dispose);
      await settings.importImage('first');
      store.failCleanup = true;
      await settings.importImage('second');
      expect(settings.value.options.asset, assetB);
      expect(store.files.length, 2);
      store.failCleanup = false;
      await settings.restore();
      expect(store.files.keys, [assetB]);
    },
  );

  test(
    'image cache revision advances across reimport, restore and removal',
    () async {
      final store = MemoryWallpaperStore();
      final settings = WallpaperSettings(store: store);
      addTearDown(settings.dispose);
      await settings.importImage('first');
      final first = settings.value.imageRevision;
      await settings.adjust(blur: 12);
      expect(settings.value.imageRevision, first);
      await settings.importImage('first');
      expect(settings.value.imageRevision, greaterThan(first));
      final second = settings.value.imageRevision;
      await settings.restore();
      expect(settings.value.imageRevision, greaterThan(second));
      final third = settings.value.imageRevision;
      await settings.remove();
      await settings.importImage('first');
      expect(settings.value.imageRevision, greaterThan(third));
    },
  );

  test('missing asset or failed native lookup uses solid UI without losing selection', () async {
    final store = MemoryWallpaperStore();
    final settings = WallpaperSettings(store: store);
    addTearDown(settings.dispose);
    await settings.importImage('first');
    store.files.clear();
    await settings.restore();
    expect(settings.value.missing, isTrue);
    expect(settings.value.active, isFalse);
    expect(settings.value.options.asset, assetA);
    store.failResolve = true;
    await settings.restore();
    expect(settings.value.missing, isTrue);
    expect(settings.value.active, isFalse);
  });

  for (final corrupt in ['not-json', '[1,2]', 42]) {
    test(
      'corrupt preference $corrupt never blocks startup or prunes assets',
      () async {
        SharedPreferences.setMockInitialValues({
          WallpaperSettings.preferenceKey: corrupt,
        });
        final store = MemoryWallpaperStore()..files[assetA] = 'original copy';
        final settings = WallpaperSettings(store: store);
        addTearDown(settings.dispose);
        await settings.restore();
        expect(settings.value.active, isFalse);
        expect(settings.value.options.asset, isNull);
        expect(store.cleanups, isEmpty);
        expect(store.files, contains(assetA));
      },
    );
  }
}
