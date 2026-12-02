# Local review

External Claude analysis/review skipped per machine override. Manual local review found no remaining Critical or Warning issues.

Reproduced: actual glass pixel tests failed in both themes during280→299ms compact fade. Light sample switched from[167,167,168] to[186,208,222] despite a nearly complete fade, i.e. color-channel jumps19/41/54; dark sample also jumped. Merely isolating backdrop groups or selecting src blend did not fix the measured transition.

Final: GlassDockLayer carries per-layer alpha. The live grouped backdrop stays outside all dock fade Opacity buffers; tint/highlight/shadow alpha and blur strength follow fade continuously. Child opacity is restricted to foreground contents, with paint-only navigation background opting out. Selected indicator/icon colors fade directly, preserving original color alpha. Every expanded/compact layer has its own stable BackdropGroup; no shared overlapping blur capture and no wallpaper snapshots. Outside this scope opacity defaults1 and existing GlassDockSurface appearance remains unchanged. Halcyon directional scale/alpha timing, spring stiffness/damping, reduced motion, input/focus/semantics gating and reversal snapshots are retained.

Spring stop tolerance changes only normalized velocity .001→.05 while keeping distance .001. Existing test fixture measures39×16ms tail frames with old tolerance and29×16ms with new tolerance (624→464ms,160ms removed); visual endpoints remain exact after settling. This is scheduling evidence, not device FPS or total GPU-time evidence. Test diagnostic print existed only in disposable isolated fixture, not shipped tests.

105 affected host tests pass: scroll_navigation, local_workspace_shell, workspace_shell, mini_player_swipe, app_page_transitions, secondary_navigation, adaptive_detail_workspace_transition. Actual light/dark glass pixels are continuous within3/255 at collapse/expand endpoints and outgoing-layer retirement. Stable player build/layout and interrupted/reduced-motion, navigation regression coverage remain passing. Scoped Flutter analyze no errors/warnings, three existing Material deprecation infos. Diff whitespace check passed. Flutter SDK D:/flutter. Logs artifacts/logs/fix-dock-glass-flash/.

Validation isolated at45467b7 because another concurrent visualization task edited the shared workspace and held a native SQLite DLL. Only three owned source/test paths plus the relevant existing spec are committed. No secrets, external runtime requests, snapshots or audio/queue behavior changes. Existing module/public settings contract unchanged; README update unnecessary.

A device was visible through adb inventory, but no APK installation, device visual capture or frame-time measurement was performed. No Android device parity or Apple verification claim.
