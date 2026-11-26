# Local review and validation

External Claude calls were disabled by machine instructions. A requested additional local review agent could not run because its workspace credits were exhausted; no external/independent review is claimed. Root inspected the runtime, native integration, import traversal, Dart metadata and authoring contracts.

Resolved findings: reject oversize result pages; retain HTTP text payloads without JSON parse/reserialize; preserve V1 manifest metadata; reject old-account page completions; avoid automatic metadata I/O on canonical direct pages; preserve typed/source IDs in V2 imports; reject inconsistent supplied totals/revisions; preserve replacement identity across renamed locators and disabled/lazy providers. All source mutations remain inside existing activation/lease/rollback paths.

Validation on Windows shared Flutter 3.50.1 / Dart 3.14.0:
- cargo test -p baka-plugin-host --test v2_contract: 9 passed, including native full 23-capability fixture, SDK HTTP/crypto/storage, cancellation and account race.
- Host axios_compat, entry_cancellation, host_shutdown, lx_compat, musicfree_exports, storage: 22 passed, 2 existing local-sample tests ignored.
- cargo test -p baka-ffi --lib plugin: 46 passed, 1 existing live QQ test ignored.
- cargo test -p baka-ffi --lib music_input: 4 passed, 1 existing live test ignored (same test as above).
- Native DLL built successfully; Flutter plugin_v2_bridge/catalog, lazy restore, variable persistence, order, music input: 12 passed.
- Flutter plugins_page, plugin_storage, plugin_batch_persistence, lx_plugin_activation: 10 passed.
- Targeted flutter analyze: zero errors/warnings, four preexisting Material import deprecation infos.
- Node author checker: minimal 2 handlers and full 23 handlers, negative page/capability checks passed; JS syntax passed. Authoring worker also ran TypeScript checkJs successfully.
- verify-change, verify-quality and verify-security scripts used a CommonJS loader workaround for machine ESM configuration; author-kit security found no findings, quality only two long-line infos. Generic change analyzer cannot count Dart additions correctly; git diff inspection was authoritative. git diff --check passed.

Build cleanup: D: ran out of space during native linking. cargo clean -p baka-ffi removed generated crate outputs, package debug info disabled for validation. A new snapshot test initially had an unmatched brace; fixed and full filtered suite rerun green. Build outputs/DLLs are ignored and excluded from commit.

Limits: no measured device speedup, production service availability proof, Android/iOS device run or desktop V2 loader. Templates are fixtures. Real sibling provider sources are inventoried but not rewritten/copied or published; typed EntityRef/media schema generation and richer typed errors remain pending as documented in SPEC. Auth/recognition callable transport does not imply complete UI. Existing V1/LX remains compatible.
