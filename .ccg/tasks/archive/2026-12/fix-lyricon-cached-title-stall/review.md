# Local review and validation

Root cause confirmed from read-only device cache inspection: 76/85 saved documents lack lyriconLines while retaining parsedLines. The provider sends empty lyrics for that old shape. Current/native-parsed sources already contain the new field, explaining why only some songs fail.

Native cache hydration now derives missing/non-array Lyricon exports from the existing repaired Line model. All original fields and existing array exports (including empty) remain unchanged; malformed/unreadable models preserve the saved document. No raw reparse, network refresh, cache deletion or hydration-time write. Existing cache/account publication fences own persistence.

Red tests reproduced two missing-export failures before the fix. Green: all 12 native lyric request/store/lifetime tests passed, including three new compatibility tests; all nine Flutter Lyricon publisher tests passed. Rust formatting/diff checks passed. Independent local analysis and final code review found no Critical/Warning. External Claude calls were not made.

ARM64 release native build and APK build passed. APK signature and arm64-only native library checks passed, with native Lyricon export, baka identifier and retained SDK license verified. Implementation commit: 29ce87b. APK SHA-256: 26d5feb6adb4f6c168865952af468972a0539cb97731c8eecc11c9c38f558ab7. Fixed device playback remains awaiting user manual verification; do not mark original integration device-complete or publish upstream PR/issues yet.
