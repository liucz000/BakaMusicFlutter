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

QRC extraction must tolerate literal, unescaped quotes in `LyricContent`.
The native decoder recognizes a closing quote by the following XML tag tail,
including optional attributes, and preserves entities and untimed text. Do not
restore first-quote extraction: NEON (QQ song 733159779) otherwise truncates at
the quoted word near 22 seconds. BakaMusic's reference decoder scans QRC timed
lines directly, so it does not truncate there. Native unit tests cover both
quote delimiters and tag tails; `qrc_literal_quotes_survive_plugin_parse_and_download`
covers translation, romanization, word timing and exported LRC round trips.

2026-11-02 host validation: the supplied QQ plugin returned NEON through
199.338 seconds after this fix (88 native rows, including background vocals).
All 78 reference rows have matching text and timestamps after trimming trailing
whitespace; native parsing additionally separates 10 background-vocal rows.
Compared against the adjacent BakaMusic decoder and renderer parser source;
this is host/plugin evidence, not Android or iOS device evidence.

Rendering remains Flutter-native, not a DOM AMLL renderer: timeline overlap,
word timing, translations, romanization and word float curve are ported;
full DOM spring layout/emphasis/ruby drawing are not included in this patch.
