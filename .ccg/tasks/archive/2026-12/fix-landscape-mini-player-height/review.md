Local review: no Critical or Warning findings.

Root cause: the queue control's Align only set widthFactor. Under the finite loose vertical constraints of the landscape MiuixScaffold bottom bar, it expanded to the available height and made the entire glass mini-player fill the content area. Portrait dock children had unbounded height and concealed the error.

Fix: heightFactor: 1 lets queue controls determine their natural height while retaining the existing width animation, clipping, pointer and semantics behavior. The collapsed portrait parent still imposes its fixed 64px frame.

Regression evidence: both new light/dark real-shell scenarios failed before the fix with a 388px player in a 400px viewport; both passed after. They cover initial landscape, portrait collapse at 60ms, immediate rotation, settled layout and queue-button hit testing.

Validation: 101 tests passed across dock_player_morph_test, scroll_navigation_test, mini_player_swipe_test, mini_player_track_transition_test, app_page_transitions_test, secondary_navigation_test and adaptive_detail_workspace_transition_test. Dart analysis has no errors or warnings; two existing Material import deprecation infos remain in the selected files.

Device/build validation: release arm64 APK built successfully with D:\flutter; ZIP inspection confirmed arm64-v8a is the only native ABI. Covered install succeeded without clearing app data on the connected Android 17 phone. Screenshots verified the online workspace landscape mini-player before/after, portrait expanded and collapsed states, and return to landscape after collapse. Original system autorotation settings restored. Real Microsoft YaHei font replay: all 30 dock morph tests passed (text scaling 1.0/1.1/1.5/2.0).

External Claude analysis and review were not executed, following the explicit machine-wide user override.
