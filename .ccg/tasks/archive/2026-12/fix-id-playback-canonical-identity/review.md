# Review

Responsibility: shared native client input resolution. Provider and SDK return canonical song IDs; ordinary metadata enrichment intentionally preserves an existing ID and was wrongly reused to establish initial identity.

Initial resolution now uses typed canonical identity and retained link context, binds provider ownership, rejects unresolved link echoes and wrong entity kinds, falls back to metadata for collection-only link handlers, and reuses canonical queue entries. Ordinary metadata refresh identity protection is unchanged.

Read-only peer review found echoed-link acceptance and collection-only fallback issues; both fixed and covered by regression tests. Final review found no blocking issue. External Claude was not invoked per user instruction.

Validation:
- Red regression reproduced original caption-as-ID failure before the fix.
- cargo test -p baka-ffi --lib: 604 passed, 17 ignored, no failures.
- cargo build -p baka-ffi --lib: passed.
- flutter test --no-pub test/music_input_test.dart: 7 passed against rebuilt DLL.
- Installed provider source validation via real DLL: three providers, share-caption and bare ID paths, including song identity copy output, passed. Host network validation does not prove device audio playback.
- Focused Dart analysis: no errors; one existing material import deprecation info.
- Extended playback_switch_diagnosis_test fails on provider_context_changed after its auth.logout fixture mutates plugin context; later source assertion is not entered. No change made to unrelated authentication/context behavior.
- git diff --check passed. iOS living status updated locally; no Apple build or device result claimed.