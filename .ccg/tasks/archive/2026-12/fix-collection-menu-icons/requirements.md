# Scope
Inspect every action in the shared collection toolbar overflow and all extra-action callers. Restore icons matching the expanded toolbar. Preserve visibility, disabled state, callbacks and unrelated pending selection changes.

# Findings
The shared overflow omitted icons for details, download and save. Refresh and local rename/delete already supply icons. Historical compact-toolbar code also omitted these icons while the expanded toolbar supplied them. No shared menu rendering change is needed.

# Acceptance
Portrait/landscape playlist and album overflow show the applicable icons, including disabled download; save/refresh callbacks remain operational. Run targeted widget tests, analyzer, ARM64 build and inspect the connected device if available.
