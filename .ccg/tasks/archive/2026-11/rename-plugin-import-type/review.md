Local review: only the import option/selected caption and two hero headlines change; tab labels, descriptions, layout and runtime v2/lx identifiers remain intact. Existing translations are reused for Music provider and two new headlines are synchronized across both catalogs and generated Dart. No new shared specification is needed for this copy-only change. External Claude calls were skipped per the explicit machine-wide override.

Validation:
- D:\flutter\bin\flutter.bat test test/plugin_import_panel_test.dart test/localization_test.dart --reporter expanded: 20 passed.
- D:\flutter\bin\dart.bat analyze lib/features/plugins/plugins_page.dart test/plugin_import_panel_test.dart: no issues.
- git diff --check: passed.
- Widget assertions cover both switched hero headlines and selected import labels; native import regression cases still pass. No physical-device visual evidence was collected.
