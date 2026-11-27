# Review and validation

## Delivered

- New local `D:/Github/Music/baka-plugin-dev` repository: Chinese V2 quickstart, full tutorial, manifest/entity/pagination/resolver contract, all 26 capability references, SDK reference, seven finished public-provider reading routes, testing/release guide and installable root skill.
- Reused canonical authoring validator, shared vectors and contract tests with source/license preservation. Added strict no-BOM source checks, complete 26-capability fixtures, explicit search-kind support, deterministic Node tests, actual-host tests, documentation checks and CI.
- Removed all eight legacy guide/template/checker files from BakaMusic; both READMEs contain only an independent-repository authoring reference. Removed the obsolete ignore allowlist entry. Application runtimes remain outside scope.

## Review findings and fixes

- Source research found old full-fixture coverage omitted three capabilities. Added real fixture handlers and coverage for all 26 transport entrypoints.
- Corrected strict first-line behavior: real native source rejects a UTF-8 BOM even though the old checker stripped it.
- Actual-host verification established missing storage values are `undefined` inside handlers. Widened local declarations and documented nullish normalization; no runtime change.
- Complete fixture previously returned music for unsupported lyric searches. Declared four supported kinds, rejected unsupported kinds and added observable per-kind assertions.
- Independent reviewer identified one inaccurate metadata-freezing statement. Clarified that native registration and `contract.validateManifest` use immutable snapshots, while `check.load` returns mutable source exports.
- Documented actual public daily.items behavior and public/internal package separation instead of imposing fixture-only schemas.
- Inspected Apple proxy-to-plugin request wrapping and recorded its `{payload}` versus raw-envelope discrepancy as an integration verification point, without inventing another public API or changing playback code.
- Final independent review: no unresolved material findings.

## Validation

New repository:

- `npm test`: 16 passed, 1 optional native suite explicitly skipped without probe; no failures.
- Configured `npm run test:native`: 8 passed using the existing actual `v2_probe.exe` and loopback-only HTTP. Rechecked after the final fixture change.
- `npm run check`: provider/resolver fixtures and all 26 full-fixture handlers passed; negative contract/page checks passed.
- `npm run check:docs`: 13 Markdown files, no link/anchor/encoding/fence errors.
- `python -X utf8 .../skill-creator/scripts/quick_validate.py .../baka-plugin-dev`: passed. The initial Windows-default GBK decode was corrected by invoking Python UTF-8 mode; skill files remain UTF-8.
- Verified eight reused-source snapshots plus fifteen reference-file hashes against actual upstream working-tree bytes; bundled hashes normalize CRLF/LF for portability.
- Skill UI metadata: 28-character description, valid invocation prompt.
- Local quality/security/module/change scans: passed; module scanner's generic missing `src` warning is expected for assets/scripts-based skill layout. Generic CCG scripts required a CommonJS loader because the machine-wide parent package marks `.js` as ESM. No skill sources were changed to bypass checks.
- `git diff --check` and staged-file inspection passed.

Independent forward-test:

- A separate reviewer used the skill to author a new provider in OS temp, without receiving the implementation.
- Ran syntax and authoring checker from outside the skill directory.
- Real QuickJS search and media.resolve reported `lean:true`; assertions proved numeric ID 7, duration 180.5 seconds, limit 1, final null cursor, total 1 and expected source URL/quality.
- Exactly two loopback requests, no external calls. Scratch files removed.

BakaMusic:

- `npm exec tsc -- --noEmit --pretty false`: passed.
- `npm exec eslint -- ./src`: passed.
- Complete `npm test`: passed, including plugin imports and all configured regressions.
- No old guide/template/checker path references remain; both new README links resolve to the sibling checkout.
- Commit hook respected; final working tree clean.

## Commits and limits

- `baka-plugin-dev`: `20cd32f` (`feat: add V2 plugin developer skill and authoritative authoring toolkit`).
- `BakaMusic`: `f2a112b` (`docs(plugins): move authoring documentation to dedicated V2 skill repository`).
- Flutter: this commit contains task archive and only this task's spec addition; unrelated phone-import changes remain unstaged.
- No remote repository or push, no automatic skill/client installation, no live source or device playback proof, no Electron V2 runtime migration. Existing native probe used; no application build required for this documentation/tooling change.
- External Claude calls skipped as explicitly required by the machine-wide user override. Local source review, independent skill exercise and tests ran instead.
