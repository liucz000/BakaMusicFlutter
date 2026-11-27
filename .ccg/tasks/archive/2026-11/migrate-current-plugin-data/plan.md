# Plan

1. Lead: implement bridge migration targets and explicit migration orchestration using the existing guarded storage/native queue migration; preserve plugin installations.
2. Test worker: own test/plugin_data_migration_test.dart, exercising real DB data, queue/prefs/download callbacks, failed retries and admission limits.
3. Locale worker: own lib/l10n/en.json, lib/l10n/zh_Hant.json, lib/l10n/catalog.dart; add supplied UI translations.
4. Lead: add migration picker/confirmation through existing overflow menu, add widget coverage in test/plugins_page_test.dart.
5. Local review plus focused regression, analyze, resolve findings; update existing plugin docs/spec if a stable convention emerged.
6. Archive task and atomically commit only feature/tests/docs; no push.
