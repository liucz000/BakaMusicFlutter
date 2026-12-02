# Local review

Title activates the existing fresh metadata callback only when one is supplied. It remains a plain-looking, keyboard/semantics-accessible text button, with a refresh hint and no added icon. Initial loading and refresh both block duplicate requests. Busy completion is mounted/generation guarded. Existing rows and failed-refresh retry remain available; playback-details appearance and navigation are preserved.

Validation: all 11 track_quality_picker_test.dart tests passed, including title refresh after failure, retained rows, initial-load and in-flight duplicate suppression, responsive title placement, size alignment, details round trips and error retry. Targeted flutter analyze --no-fatal-infos completed with only two existing deprecated Material-import infos. git diff --check passed.

No Critical or Warning findings remain in local review. External Claude review was skipped per user instruction. No user-facing documentation/spec update needed for this narrow interaction change; no device proof claimed.
