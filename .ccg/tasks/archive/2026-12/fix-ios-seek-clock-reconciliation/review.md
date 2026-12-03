# Local review

The prior clock rebased on seek discontinuity but accepted queued old position samples immediately afterward. A held transport seek from 10s to 30s with a late 10s sample reproduced both old highlighting and old scroll anchor before the repair (two failures). This is host reproduction of a vulnerable event ordering consistent with the reported latest iOS behavior, not device tracing or device acceptance.

The transport publishes pending and completed seek presentation state independently of the platform discontinuity stream. The lyric clock fences position samples, redundant discontinuities and interpolation while pending, then rebases from the native result. A new player binding adopts pending state without replaying completed history. Request/source guards and invalidation at selection, load, timeout, stop, video switching and disposal retire obsolete completions. Persistence also excludes obsolete completions. Native timeline/offset arithmetic and rendering remain unchanged.

Critical: none found in local review. Checked listener disposal, paused seeks without further position samples, playback interpolation, repeated/small/backward seeks, native result adjustment, failed seek rollback, overlapping completions, source selection and playback disposal. External Claude was not invoked, per machine-wide prohibition.

Validation on Windows with the shared Flutter SDK:
- 163 player/lyric/slider/iOS event regressions passed across 14 test files.
- After the selection-invalidation refinement, 36 lyric/seek/loading/iOS-event regressions passed across 4 files; these overlap the broader suite.
- Real pointer tap and backward drag in iOS portrait with animations enabled passed for both lyric highlight and final scroll position while native completion was held and an old position was delivered. Separate direct transport and progress callback cases cover missing discontinuity events.
- Scoped Dart analysis: no errors/warnings; two existing Material import deprecation infos.
- Diff whitespace check passed. Unrelated native lyric-edit work is excluded.

No Apple build, simulator, affected-iPhone check or new IPA was produced. A fresh iOS build and affected-iPhone slider/direct seek/lyric tap comparison remain the acceptance gate; signing/renewal limits and other platform parity gates remain open.
