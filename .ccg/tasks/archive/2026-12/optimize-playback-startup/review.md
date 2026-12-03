# Local review and validation

No blocking findings in final local review. External Claude calls were not run, as required by the machine override. The exploratory read-ahead cache was discarded; delivered code retains only bytes already received and one original Range response during MP4 discovery.

## Delivered behavior
- DTS indexing and fallback format discovery share a reader with independent logical budgets. Opt-in prefix retention is capped at 256 KiB and a single parked response; ordinary decoder readers leave it disabled.
- Restored queue readiness and autoplay do not await optional tag/artwork hydration. Required library binding remains awaited. Existing token/track/resolver fences reject late results.
- Tests wait for eventual presentation explicitly. A pre-existing local playback test failure (library open count at line 655) reproduced with original production and test files; its fixture now distinguishes library opening from audio loading and retains the delayed-reopen regression.

## Evidence
`cargo test --manifest-path rust/Cargo.toml -p baka-proxy` with RUST_MIN_STACK=16777216: 123 passed, 9 explicitly ignored. The enlarged test-thread stack avoids the existing DTS host stack overflow; no production stack policy changed. Coverage includes shared original/remote/Darwin PCM and seeks, cancellation, revocation, encrypted sources, FLAC/Vorbis and DTS/EAC3.

Independent original-behavior reader compared with retained-prefix discovery:
| fixture | requests before/after | requested range bytes before/after |
|---|---|---|
| ALAC16 | 3 / 2 | 122187 / 61530 |
| ALAC24 | 5 / 3 | 853690 / 329402 |
| AAC | 2 / 1 | 50622 / 25311 |
| EAC3 | 2 / 1 | 13670 / 6835 |

Controlled fragmented-body regression holds the initial body, seeks to the tail, replays prefix, resumes the held response with exactly two requests, then checks EOF/backward replay and cancellation with another response parked. Cached reads still debit the parser budget.

Eight focused Flutter files: 38 passed. Separate fresh-isolate workspace held-hydration test: 1 passed. Scoped Flutter analysis: no errors/warnings, one pre-existing deprecated Material import info. rustfmt scoped check and git diff --check pass. verify-change succeeds; verify-quality flags existing flac.rs file length and an existing long line. Skill scripts needed temporary CommonJS copies because machine package.json marks .js as ESM; source skills unchanged. Change scanner has limited Dart/numstat support; manual diff review supplements it.

## Limits
Requested ranges are not actual transferred-byte measurements. Additional prefix data is up to 256 KiB per discovery plus a parked HTTP response and transport buffers; no RSS reduction or whole-app speed percentage is claimed. Host evidence is not device startup/listening proof. No Apple build or device benchmark was run. Apple verification, parity and free-account signing/renewal limitations remain pending. No APK requested or built. Existing user lyrics.rs changes remain excluded.
