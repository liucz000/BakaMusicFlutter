# Local review

- Existing _currentChanged listener already calls setState and retires stale arrival/visibility state. Read its current value directly during build instead of attaching a second listener via ValueListenableBuilder.
- No notification timing, selection identity, scrolling, route/back behavior or visual structure changed beyond removing the redundant stateful listener element.
- Baseline listener-count test failed with 2; candidate passes with 1. Covers current value changes, replacing the notifier, null notifier/value, restoration and zero listeners after disposal.
- 50 tests passed across locator, lazy local current-track hydration, batch selection and queue panel. Includes 50000-track lookup, variable-height distant location, duplicates, reordering and rotation/large text surfaces.
- Targeted analyzer passed with no errors/warnings (--no-fatal-infos), existing material deprecation info only; git diff --check passed. Manual diff reviewed with whitespace ignored to isolate wrapper removal.
- No device FPS claim; eliminated one listener/callback and nested builder per mounted locator. Existing behavior/spec unchanged, no public documentation update. External Claude disabled.
