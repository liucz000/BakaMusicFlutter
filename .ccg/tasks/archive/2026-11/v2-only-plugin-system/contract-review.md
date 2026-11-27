# Contract slice local review (2026-11-27, fixes re-reviewed)

Scope: native and Dart executable plugin contracts, their tests, the Node publication checker/shared vectors, authoring types/examples, and `docs/design/plugin-v2/CANONICAL_CONTRACT.md`. This is a staged contract slice. It does not activate V2-only runtime execution, migrate persisted records, rewrite production providers or prove device/service behavior.

## Critical

None found.

## Warning

None outstanding from this review after the corrections below.

## Resolved findings

1. **Numeric parity: resolved.** `rust/crates/baka-core/src/plugin_contract.rs:139` accepts numeric apiVersion equal to 2 then stores canonical integer 2. `EntityId::try_from` at :389 retains safe integer values and at :396 normalizes finite, integral safe floating values to i64. `lib/plugins/plugin_contract.dart:109` similarly accepts equivalent numeric API versions and stores 2; its EntityRef branch at :274 checks finite/integral/safe bounds and uses `toInt`. Node `contract.cjs` uses Number.isSafeInteger and canonicalizes negative zero to zero. String IDs remain strings, including `"7"`, distinct from numeric 7. Shared `contract-vectors.json` now includes apiVersion 2.0 and `validEntityRefs`/`invalidEntityRefs`, consumed by all three suites. Rust source tests cover exponent notation and safe integral floats; Dart tests cover normalization and canonical integer equality. `CANONICAL_CONTRACT.md` explicitly states 7/7.0/7e0 equivalence and string/number distinction.

2. **Global duplicate registry identity: resolved.** Rust `ResolverBinding::validate` at `plugin_contract.rs:324` now collects every registry id in a HashSet before bound-package lookup and rejects any duplicate. Its regression at :703 adds two unrelated duplicate packages. This matches the existing whole-registry duplicate check in Dart and Node. Enabled-state, exact-id, kind, media.prepare and source compatibility checks remain intact.

3. **Node metadata loss for non-JSON values: resolved.** `plugins/v2/contract.cjs:34` now rejects Date/Map/Set by object tag while permitting cross-realm JSON records from checker VM execution. Array validation requires each index to be an own property and rejects extra enumerable fields. Existing recursive ancestor tracking rejects cycles, while immutable detached snapshots retain valid nested metadata. `contract.test.cjs:36` explicitly rejects Date, Map, Set and sparse arrays alongside nonfinite/unsupported/cyclic data. Both checker examples still pass, demonstrating the cross-realm manifest path remains valid.

## Info

- The previously assigned Dart cycle correction is present: `_snapshot` uses an identity ancestor set and removes the current node in finally, so cycles fail while repeated acyclic subtrees remain valid. Dedicated map/list/mixed-cycle and shared-subtree tests are present.
- Native valid_text excludes FEFF-only blanks as well as Unicode whitespace. Full name/author/extra metadata are preserved without trimming or rewriting author attribution. Shared contract vectors continue to verify complete metadata roundtrips.
- Named `ProviderManifest`, `ResolverManifest`, `Provider`, `Resolver` and `Plugin` declarations now distinguish package roles. `ResolverMediaRequest` requires providerId, sourceId, entity, quality and provider-generated context. Resolver media.resolve is required; optional video/license declarations do not expose search, entities or lyrics. Provider media.resolve no longer implies the resolver envelope.
- Canonical documentation accurately separates implemented contract/fixtures from pending runtime, registry, persisted migration and seven-provider cutover. It documents explicit bindings, selected-resolver failure, typed identity, metadata retention, direct cursors, update rollback and deferred download P0. No complete migration claim was found.
- Shared fixtures currently centralize manifests and entities; binding behavior remains covered by parallel language-specific tests rather than shared registry fixtures. Existing enabled/missing/kind/source/duplicate/prepare tests and this source review provide adequate coverage for this staged slice.

## Validation evidence

Personally re-run after corrections:

- `node --test plugins/v2/contract.test.cjs`: PASS, 5 tests.
- `node plugins/v2/check.cjs`: PASS, minimal fixture 3 declared handlers, full fixture 23; negative page/capability checks passed.

Reported by root/implementation workers, not independently rerun by this reviewer:

- Rust core: 76 passed, 3 ignored.
- Dart contract: 10 passed; affected analyze clean.
- Native host v2_contract: 9 passed.
- Ephemeral pinned TypeScript 5.9.3 strict checkJs: passed.

Only this review report was written during the review/re-review task. No Claude calls, sub-agents, live services or physical devices were used.
