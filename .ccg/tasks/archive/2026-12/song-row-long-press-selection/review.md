# Local review

No unresolved findings after local diff review. External Claude calls were skipped
under the machine-wide user override.

- Shared song rows accept an optional long-press callback without changing layout.
  Suppress descendant long-press tooltip triggers only for rows using this entry;
  otherwise the artwork play button consumes the hold. Tap handlers remain intact.
- Online collections select the typed native identity; local playlists select the
  track/asset pair; shared local lists select their existing native track ID.
- Existing frozen snapshots, heading entry, range anchors, busy guards and removal
  permissions remain in use. Entering selection clears the range anchor and selects
  only the touched song. Track pickers do not acquire this management gesture.
- Regression covers body and artwork holds in all three owners, numeric/string ID
  distinction, tap selection, exiting/re-entering from the heading, and ordinary
  row/artwork/overflow taps. Existing selection/range/action/local-page tests ran.

Validation: 115 Flutter tests passed across seven focused suites. Focused Flutter
analysis has no errors or warnings (five Material
import deprecation infos); Dart formatting and git diff whitespace check passed.
Host tests do not constitute device verification. No storage changes or APK build.
