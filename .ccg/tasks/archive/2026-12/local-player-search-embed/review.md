# Local review

External Claude calls were skipped under the machine-wide user override. Lead review plus an independent local agent review ran.

## Resolved findings
- Unsupported custom tag markers do not work across containers. Replaced with a durable native per-asset preference; valid embedded lyrics win while empty embedded lyrics retain sidecar fallback.
- Provider descriptors cannot support directory-style atomic replacement. Reconcile observed original state after a late write error while preserving the original diagnostic. No copied-file fallback.
- Cover readback must compare embedded bytes; MP4 picture types differ from ID3/FLAC.
- Reuse the existing artwork transport and its native workspace permits/cancellation for selected cover fetching.

## Security decisions
Native validates track+asset ownership, available source/generation, authorized bound original, path traversal/static symlinks and file observation. Android requests granted read/write access and uses nontruncating rw descriptors scoped through completion. Read refusal and write refusal remain distinct; read-only originals stay readable. A file-path replacement race by an external actor remains part of the existing filesystem access model. Provider writes are in-place and therefore cannot promise crash-atomic replacement.

The verify-security scanner ran via a temporary CommonJS-compatible copy (installed skill's package context treats its CommonJS script as ESM); its direct file API checked 9 changed files and found no reported patterns. The scanner has limited Rust/Dart/Kotlin rules, so local review and actual original-file tests provide the relevant authorization/data-preservation coverage.

## Final validation
- Flutter targeted suite (8 files): 67 passed, including original tag end-to-end, menus, Android access, player loading, route transitions and lyric search generation.
- Final end-to-end rerun after adding playing restoration and pause-during-write cases: passed.
- Native local library: 69 passed, 1 ignored; tag writers: 12 passed; originals: 3 passed.
- MP3/FLAC/M4A readback and original audio byte preservation covered. Windows held native readers preserve old bytes through both edits, denied-delete-sharing readers leave originals unchanged, and temporary files are cleaned.
- Dart analysis passes with no errors/warnings; existing SDK material deprecation and one existing async-context info remain.
- Android Kotlin compileDebugKotlin passed with preexisting native runtime inventory gate excluded; normal compile blocked by stale existing x86_64 native artifact. No Android device validation claimed.
- git diff --cached --check passed. Unrelated pre-existing and concurrently changing playback/codec work excluded via selective index staging.

## Playback write coordination
Android provider edits stop the matching decoder before in-place mutation and reload at the preserved position and play/pause intent afterwards. Selecting another song suppresses restoration. Selecting the written song waits on its asset-specific barrier. A failed write still rebuilds playback while preserving the primary error. Directory atomic edits retain open native readers; Windows uses POSIX rename with an NT destination spelling rather than Win32 verbatim-path spelling. The Windows FFI layout, counted UTF-16 buffer, access/share flags and handle cleanup were reviewed, with the OS diagnostic captured before closing the handle.
