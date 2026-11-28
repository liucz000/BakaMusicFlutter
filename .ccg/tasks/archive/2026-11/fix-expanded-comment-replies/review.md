# Local review

External Claude is disabled by the machine-wide user override; no external model calls ran.

## Root cause and scope

A quoted parent body lacked a PageStorageKey inside an expanded reply tile. Its SelectableText restored the tile's boolean expansion state as a double scroll offset, producing a Flutter ErrorWidget in release builds. The pre-fix asynchronous-reply regression reproduced `type bool is not a subtype of type double?` and two ErrorWidgets. A quote-body key isolates that state. Existing primary bodies were already keyed.

The comments header restores the previous 评论 title typography and positions the existing, unchanged hot/latest ChoiceChips at the right. The right group wraps on constrained widths. Default hot sorting and callbacks remain intact. No provider, Rust, navigation, theme or storage migration changes.

## Validation

- Comment widget suite: 21 passed, including three added cases for the quoted reply regression and narrow/large-text header alignment.
- Scoped Flutter analysis with --no-fatal-infos: passed; only the same two pre-existing material.dart deprecation infos.
- Local diff review: no critical or warning findings; changes restricted to comment UI, regression tests and project knowledge/task records.
- Shared D:/flutter SDK arm64 release build: passed (242.7s); APK verified with apksigner, and ZIP native-library inventory contains only arm64-v8a.
- Physical device: adb install -r succeeded, preserving app data. Reopened the same song comments; visually checked the restored 评论 heading and unchanged right-side hot/latest tabs. Expanded a live reply thread: multiple quoted authors, avatars and body texts render, including a long quotation with its fold affordance, with no gray error rectangle in the inspected area.
- Bounded PID logcat check matched no type-cast/render/crash errors; visual inspection and the failing-then-passing widget regression are the primary evidence.
- Private screenshots, UI hierarchy and raw logs remain ignored and are excluded from commits.
- Implementation commit: 9658ab8 (SSH signature verified).
