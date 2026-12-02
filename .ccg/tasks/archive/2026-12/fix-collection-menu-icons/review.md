# Local review

External Claude calls were skipped as required by the machine-wide user override.

Critical: none.
Warning: none.
Info: Both the shared view and its new test use the existing Material import convention, which the installed Flutter SDK reports as deprecated. Analyzer with --no-fatal-infos passes without errors or warnings.

Reviewed the staged diff: only details/download/save icon arguments and the dedicated regression test are included. Expanded toolbar glyphs match the added overflow glyphs. Shared menu rendering, visibility conditions, disabled handling and callbacks are unchanged. Local rename/delete callers already provide icons. Existing pending selection-toolbar changes remain outside the staged diff.

Validation:
- collection_overflow_icons_test.dart, collection_toolbar_insets_test.dart, baka_menu_test.dart: 16 passed.
- collection_orientation_regression_test.dart, local_playlists_page_test.dart: 50 passed.
- flutter analyze --no-fatal-infos (changed Dart files): passes, 2 informational import deprecations.
- git diff --cached --check: passes.
- Device before-fix screenshot reproduces missing download/save icons; refresh renders correctly.
- ARM64 release build succeeded; ZIP inspection confirms arm64-v8a only. Installed with adb install -r successfully. Device after-fix screenshot confirms download/save/refresh icons render together; landscape details is covered by widget tests. Evidence remains ignored under artifacts/logs/fix-collection-menu-icons/.
