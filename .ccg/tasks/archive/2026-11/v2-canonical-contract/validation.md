# Validation

Feature commit: f9446e6.

- cargo test -p baka-core: 76 passed, 3 ignored; includes 6 contract tests and shared fixtures.
- cargo test -p baka-plugin-host --test v2_contract --config profile.test.package.baka-plugin-host.debug=0: 9 passed. This is regression coverage of the currently retained transitional runtime, not proof of V2-only removal.
- D:/flutter/bin/flutter.bat test test/plugins/plugin_contract_test.dart: 10 passed.
- D:/flutter/bin/dart.bat analyze lib/plugins/plugin_contract.dart test/plugins/plugin_contract_test.dart: no issues.
- node --test plugins/v2/contract.test.cjs: 5 passed. Shared vectors: 4 valid/38 invalid manifests; 8 valid/11 invalid entity refs.
- node plugins/v2/check.cjs: minimal provider 3 handler smoke checks and full fixture23 plus negative page/capability checks passed.
- TypeScript5.9.3 strict noEmit checkJs on all3 authoring JS templates: passed via ephemeral npm exec. Existing machine tsc shim missing its target package; no machine configuration changed.
- Local cross-language review: all3 warnings corrected and re-reviewed; no Critical/unresolved Warning findings.
- verify-change and verify-security scripts passed within their supported file coverage. Module scanner finds authoring docs/code/tests; it does not recognize Dart layout, whose actual sources/tests/analyzer were verified directly. Quality scanner scans0 Dart files, so it is not evidence of Dart quality.
- git diff --cached --check passed before feature commit.

No full runtime cutover, primary provider rewrite, persisted migration, APK/live service or device validation is claimed. Download P0 remains deferred. Claude not called; no push.
