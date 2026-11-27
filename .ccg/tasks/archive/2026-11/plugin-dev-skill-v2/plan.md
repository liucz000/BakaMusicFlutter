# Implementation plan

## Source inventory and analysis

- Runtime: `rust/crates/baka-plugin-host/src/{host.rs,v2.rs,v2.js,v2_bridge.js,shim/v2_native.rs}`; canonical validation: `rust/crates/baka-core/src/plugin_contract.rs`.
- Current spec: `docs/design/plugin-v2/{SPEC.md,CANONICAL_CONTRACT.md,DOWNLOADS.md,DOWNLOAD_IMPLEMENTATION.md,UPGRADE_RECOVERY.md}`. Proposals/options are historical.
- Shared authoring vectors/tooling: `docs/design/plugin-v2/authoring/`.
- Finished public implementations: sibling `baka-plugins/plugins/v2/{wy,qq,kw,kg,mg,bilibili,am}.js` plus README/build metadata and regression tests.
- Existing Electron authoring docs are legacy. Electron support is not upgraded by moving documentation.

## File ownership

1. Lead: new repo root `README.md`, `SKILL.md`, `DESIGN.md`, `AGENTS.md`, `LICENSE`, `agents/openai.yaml`, `.gitignore`, `references/{quickstart.md,development-guide.md,testing-and-release.md,source-map.md}`; BakaMusic README references and legacy-doc removal; task records, integration verification and commits.
2. SDK worker: new repo `references/sdk.md` only. Verify signatures/limits and exact actual-host commands, then write Chinese SDK reference.
3. Contract worker: new repo `references/{contract.md,capabilities.md,production-examples.md}` only. Compare source implementation and all seven finished public providers; record exact source paths and supported workflows.
4. Toolkit worker: new repo `assets/authoring/`, `scripts/`, `tests/`, `package.json`, `.github/workflows/validate.yml`, `UPSTREAM.json` only. Reuse checked authoring contracts/types/vectors with provenance, add useful validation and actual-host tests without legacy runtime code.

Workers must not spawn, modify unowned paths, revert others, commit, invoke Claude or access live provider services. Dependencies on root docs are verified after all workers finish.

## Verification and completion

- Run toolkit test suite and negative vectors, JavaScript syntax checks, links/encoding checks, skill validator and real native probe against deterministic local fixtures.
- Local independent review against runtime and production source. Fix material findings and rerun affected checks.
- Verify BakaMusic documentation references and relevant checks; changes there are documentation-only.
- Inspect staged files separately in each repository, commit independently, archive task into Flutter `.ccg/tasks/archive/2026-11/plugin-dev-skill-v2` and commit only its exact records. Preserve unrelated Flutter modifications. No push.
