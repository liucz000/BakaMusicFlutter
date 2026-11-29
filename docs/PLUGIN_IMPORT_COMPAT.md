# Plugin import compatibility

## LX optional configuration events

- `showConfigView` registration no longer aborts import or replaces the music URL
  handler. Sending a view is accepted without logging its potentially private data.
- This is import compatibility only: configuration view rendering and saving are
  not implemented. Existing settings embedded in a script remain unchanged.
- Desktop reference: `BakaMusic/src/shared/plugin-manager/utility/lx-plugin-host.ts`.
  Its `on` method is asynchronous: an unsupported event rejects a Promise instead
  of throwing synchronously into script evaluation. Flutter's former synchronous
  exception stopped the script before `inited`. The explicit optional event here
  avoids both that import failure and an unhandled rejection.
- Validation: two offline LX event tests, 37 plugin-host unit tests, eight FFI
  tests matching `lx`, and an import-only probe of the reported local script passed.
  This is host evidence, not device or live playback verification.
- Local sample probe (scripts and credentials stay outside the repository): set
  `BAKA_LX_IMPORT_SAMPLE`, then run from `rust/`:
  `cargo test -p baka-plugin-host --test lx_compat local_lx_sample_imports -- --ignored`.

## Baka persistent plugin storage

`require('baka/storage')` exposes asynchronous `getItem(key)`, `setItem(key, string)`
and `removeItem(key)`. Missing keys return null. The host receives an absolute
application-support `plugin-storage` directory from Flutter; plugins cannot choose
paths. Native Rust stores strings in a separate SQLite database for each stable
plugin ID (SHA-256 filename), with parameterized queries, transactional writes and
a 20 MiB quota (aggregate UTF-8 keys and values). Keys contain 1–1024 UTF-8 bytes. Storage failure rejects the call;
there is no temporary memory fallback. Reloads, lazy initialization and download
hosts use the same directory. Clearing app data removes stored values.

Soda 3.4.4 / Soda-K 4.1.3 require this client update for search-device persistence.
Identity is local to each plugin installation and subscription credential; it is
not synchronized across devices or between different plugins.

Validation: native storage recreation/isolation/quota tests and local QuickJS
HTTP search passed. This does not constitute Android device installation proof.
