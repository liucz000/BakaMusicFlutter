# Review

- Flattened plugin entries into one shared page surface with restrained separators and a subtle selected state. Removed the per-item card fills and outlines, retaining a quiet inset divider and the resolver action as text.
- Removed repeated category explanations while retaining the category/count control, plugin details, enable switches, ordering, and batch actions.
- Preserved existing interaction keys, wallpaper rendering, empty state, resolver binding, and reorder behavior.
- Passed: `flutter test test/plugins_page_test.dart test/plugin_batch_page_test.dart test/plugin_management_wallpaper_test.dart test/plugin_sort_page_test.dart` (23 tests).
- Passed: Dart format check and `git diff --check`.
- `flutter analyze lib/features/plugins/plugins_page.dart` reports the existing `material.dart` deprecation info at line 8; git blame attributes that import to 2026-09-10.
