# Requirements

- Retire the existing segmented variable-radius wallpaper-header blur as explicitly requested by the user.
- Use one private Gaussian backdrop filter with continuous feathering inside its existing layer. Filter pass count must stay independent of screen density/header height.
- Preserve real upper blur, sharp foreground, normal tint, seamless lower edge, high-contrast and zero-blur behavior. Suppress lower-content bleed on backends that ignore bounded sampling and cap short-header kernel reach.
- Measure the original and revised rendering paths with an isolated Android profile harness; keep host, harness-device and production-app evidence distinct.
- Regress patterned pixels and filter workload, then run shared wallpaper/header and required navigation tests plus targeted static analysis.
- Preserve unrelated staged/unstaged download/library work. Use an isolated commit index and commit only this redesign and its task records.
- External Claude analysis/review is disabled by the machine-wide user instruction. Perform local review and tests without invoking it.
