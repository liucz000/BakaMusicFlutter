# Packaged dead-code audit (2026-09-12)

This pass targets code present in production binaries, not merely unreferenced
source files that Dart tree shaking or R8 already removes.

## Removed

- `baka_platforms`: `_BakaFfi.platforms()` had no callers; application platform
  lists are derived from the plugin catalog. Its eager symbol lookup still ran
  on every FFI instance, and the exported Rust function remained in the ELF.
- `baka_reload_plugins`: all production reload calls used lazy restoration;
  no caller passed `lazy: false`. Explicit re-import already drops the snapshot
  and is validated by `baka_restore_plugins`. Removed the dead Dart selector,
  lookup and field. Both legacy Rust helpers now exist only under `cfg(test)`
  as regression-test oracles, with no C exports in shipped libraries.
- The engine's `source_urls` table: only constructed/cleared/written, never
  read after catalogs started retaining metadata. Removed its lock, allocations,
  URL copies and unused `LoadedPlugin` URL/kind transport fields. Source URLs
  remain in plugin descriptors and metadata where they are actually consumed.

The current Flutter bridge and rebuilt native library must ship together. Old
external diagnostic scripts that call either removed export must migrate to
`baka_plugin_catalog` / `baka_restore_plugins`; no backwards ABI claim is made.

## Binary evidence

Compared the previously packaged libraries with rebuilt default-feature release
libraries using NDK `llvm-strip --strip-unneeded` and `llvm-nm -D --defined-only`:

| ABI | Before bytes | After bytes | Reduction | Exports |
| --- | ---: | ---: | ---: | --- |
| x86_64 | 9,778,792 | 9,775,648 | 3,144 | 23 → 21 |
| arm64-v8a | 8,594,136 | 8,591,704 | 2,432 | 23 → 21 |

These are stripped ELF sizes, not APK download-size savings. The two retired
symbols are absent on both ABIs; required restoration and lyric math exports
remain. Logs and binaries stay in ignored `artifacts/package-cleanup/`.

## Regression prevention and validation

- Packaging checks reject prebuilt native libraries containing the retired
  entry points or the archived lyric-scene export, including stale `jniLibs`.
- `production_ffi_surface_test.dart` checks actual dynamic-library exports,
  rather than merely searching source files.
- Rust FFI tests: 68 passed, 1 existing ignored test.
- Flutter full suite: 326 passed. `flutter analyze`: no issues.
- Rebuilt Android arm64/x86_64 Rust libraries and a release x86_64 APK;
  inspect the APK's extracted ELF as well as the intermediate library.

## Deliberately retained / further opportunities

- Native texture lyric rendering is already behind the non-default
  `native-lyric-renderer` feature. Its absent exports confirm it is not a current
  production payload. Keep the historical source rather than claiming source
  deletion as package savings. Active Flutter lyric rendering still depends on
  Rust glyph planning, masks, motion, timing and parsing; retain those exports.
- R8 and resource shrinking are already enabled. Do not remove JNI or Android
  manifest roots based solely on a text reference count.
- The existing APK contains a 257,628-byte Cupertino font (115,861 compressed
  bytes). There are no `CupertinoIcons` references in app/UI-library code, but
  the external path dependency `flutter_miuix` also declares `cupertino_icons`.
  Removing only the app's direct dependency would not remove that payload.
  This pass does not silently edit the sibling repository or delete fonts after
  signing; dependency/resource cleanup needs a coordinated UI-library change.
- No claim that all dynamic plugin methods are dead simply because the app
  does not name them statically: user plugins call through runtime contracts.
