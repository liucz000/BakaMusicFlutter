import 'dart:ffi';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';

void main() {
  test('production library excludes retired and archived FFI exports', () {
    final library = DynamicLibrary.open(
      Platform.isAndroid ? 'libbaka_ffi.so' : 'baka_ffi.dll',
    );
    for (final symbol in [
      'baka_restore_plugins',
      'baka_reorder_plugins',
      'baka_plugin_catalog',
      'baka_call',
      'baka_lyric_glyph_plan',
      'baka_lyric_timeline',
      'baka_lyric_mask_alpha',
      'baka_lyric_secondary_alpha',
      'baka_wallpaper',
    ]) {
      expect(library.providesSymbol(symbol), isTrue, reason: symbol);
    }
    for (final symbol in [
      'baka_platforms',
      'baka_reload_plugins',
      'baka_lyric_scene_create',
      'baka_lyric_document_set',
      'Java_cc_baka_music_NativeLyricsPlugin_nativeDraw',
    ]) {
      expect(library.providesSymbol(symbol), isFalse, reason: symbol);
    }
  });
}
