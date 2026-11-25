# Review

Scope: shared online song-list quality badge selection and regression tests.
- VN > DB > HR > SQ > HQ; HR only recognizes hires/flac24bit.
- master/dts/atmos/atmos_plus/atmos_pro do not participate in badge selection.
- Local file quality handling and badge visuals remain unchanged.
- Tests cover each included/excluded key through both metadata maps, merged priority and fallback.

Validation: 21 tests passed across discovery_and_large_collection_test.dart, local_track_actions_test.dart and mv_ffi_test.dart. Dart analyze reports no issues for both changed Dart files. Formatting and git diff --check passed.

External model limitation: both parallel analysis calls and both parallel review calls were attempted with the configured codeagent-wrapper; every Claude process exited with status 1 without findings. External cross-review was unavailable. Local manual diff review found no critical or warning issues.

Spec feedback: no new library/API conventions or non-obvious implementation lessons to add.
