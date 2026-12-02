# Review and validation

## Outcome

Player toolbar order: quality / unified playback mode / audio effects / comments (sleep timer locally) / queue. Player/song-menu entries share the same app-themed sheet. PEQ/editor/preset views, room controls and gain/band controls were visually redesigned after user feedback, rather than retaining generic settings rows. Preset browsing puts the 30 actual Salt baseline configurations first, separately from eight public AutoEq headphone profiles. The numerical Salt parameters were independently compared by ID: all names, gains and band fields match; Original's empty source chain maps to five flat editable filters.

## Reviews

Local independent code reviewer and root review found no remaining Critical or high-priority issues. External Claude was not invoked, per the machine-wide user instruction. The independent reviewer supplied stage reports; its final continuation ended with a workspace-credit error, so root performed the final verification and visual inspection rather than claiming a final external report.

Resolved findings: PCM first-enable activation/backpressure; failed source reload propagates into retryable activation; imported-preset retry is idempotent; reverb off/on clears old delay; edited EQ stops claiming the previous preset; corrupt settings show a recoverable notice; response uses the supplied source sample rate; AutoEq text export explicitly directs nonzero-postamp users to lossless JSON. System EQ launches only an available device effect panel for the active session.

## Checks

- Rust effects tests: 18 passed. Native unified-play-mode regression: 1 passed.
- Real host DLL: native settings/catalog/select/import/export/response tests passed. Native queue/toolbar/source-reload activation group: 12 passed.
- Flutter UI/player/song menu/three required navigation suites: 113 passed; includes light/dark, portrait/landscape, 2x text and both real entry/return paths. New native-preset preview exercises the real DLL and renders the Salt Clear Vocals response.
- Final export/preset cases passed after the informative text-export message and native Original reset were added.
- Android full just_audio unit suite: 26 passed; ARM64 native release built; all four new JNI exports were found in the staged shared library. App compileDebugKotlin passed with android-arm64 selected.
- Scoped Dart analysis: no errors/warnings; informational Material migration lints, one existing async-context info and the null-aware map suggestion remain.
- git diff --check passed. Module/quality/change scripts were run using unchanged local copies under a CommonJS package because the installed scripts inherit an incompatible machine-wide ESM package. Native quality scan passed. The generic scanner does not recognize Dart; its UI source/test warnings are inapplicable, with Dart analysis and actual UI tests used instead.

Visual previews were inspected with real Chinese fonts, Material glyphs and matching Miuix themes. They are host renders, not device screenshots. Local captures/build logs remain ignored under artifacts/logs/redesign-audio-effects/.

## Evidence boundaries

No APK installation, device listening, Apple build, XCTest or simulator/device verification was performed. iOS receives shared toolbar/sheet speed controls only; Android owns the new DSP route. The private ignored iOS status document is updated locally; this sanitized scope accompanies the task.

The loudness controller is a streaming K-weighted listening aid with sample limiting, not certified integrated EBU loudness or a true-peak limiter. Surround channels currently use equal weights. Reverb tails end with the source. After effects have been enabled, disabling all effects preserves normalized float samples; this is not a bit-perfect 32-bit integer output claim. Source rates/layouts remain bounded by decoder/system output support.

## Reference integrity

Salt Player 12.7.0-beta01 (2026112001) supplied the 30 verified numerical preset tables. SodaPulse 1.0.1 (2) supplied interaction references and observed default hall/compressor parameters. SodaPulse's Apple/BOSE/JBL-branded AOT preset values were not recovered and are not fabricated or relabeled as Salt data. No reference APK code or image assets were copied. Public AutoEq profiles are pinned to revision 7ae0f56d53074872b028649617a22bbb4232feb7; exact profile URLs and MIT notices are retained, and the app bundles/registers the license.

Feature commit: 64212dc. Final working-tree/staged diff checks passed. No push performed.
