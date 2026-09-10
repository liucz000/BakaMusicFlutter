# Desktop AMLL parsing port

`lyric-parser.ts` is the unmodified BakaMusic renderer parser. `entry.js` adapts
DOMParser to QuickJS and supplies missing generic TTML line keys. The generated
`../amll_parser.js` is embedded by Rust, with no runtime Node/network dependency.
Run `node scripts/build_amll_parser.cjs` from the Flutter repository to rebuild;
the script uses the adjacent BakaMusic node_modules. Pinned build inputs are in
versions.json. Preserve bundled third-party source and license notices.

QQ custom DES/zlib now runs in native Rust (`../qrc.rs`), not the vendored JS.
Simple LRC/QRC/YRC/A2 uses `../../lyric_native.rs` without loading this bundle.
Rich compatibility parsing is loaded lazily to retain remaining Baka behavior.
The plugin host decodes QQ first, then parses raw/translated/
romanized lyrics once. Dart consumes parsedLines in seconds, converting to
Duration, with its native parser retained for older native binaries.

Rendering remains Flutter-native, not a DOM AMLL renderer: timeline overlap,
word timing, translations, romanization and word float curve are ported;
full DOM spring layout/emphasis/ruby drawing are not included in this patch.
