import 'dart:async';

import 'package:baka_music/rust/wallpaper.dart';

final iconAssetA = 'app-icon-${'a' * 64}.png';
final iconAssetB = 'app-icon-${'b' * 64}.png';

class MemoryAppIconStore implements AppearanceImageStore {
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
    final asset = source == 'second' ? iconAssetB : iconAssetA;
    files[asset] = imagePath ?? '/current-container/app-icons/$asset';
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
