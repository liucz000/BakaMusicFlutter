# Authoring contract design

The [canonical specification](../CANONICAL_CONTRACT.md) defines the V2-only execution contract. `contract.cjs` validates manifests, raw entity identity and exact bindings. `check.cjs` adds declared-handler and bounded-page checks. The checker evaluates trusted source in a Node VM for authoring; it is not a production plugin sandbox.

Full JSON metadata is preserved in frozen snapshots; non-JSON objects and cyclic/sparse structures are rejected. Shared Rust/Dart/Node vectors enforce cross-language identity agreement. Tests additionally pair a provider with a resolver and preserve provider ownership when resolving media or reporting resolver failure.

Types distinguish provider and resolver capabilities. `media.prepare` belongs to the provider so no source-specific conversion table is needed in Flutter. The fixture resolver only contacts `.invalid` endpoints via a fake SDK. These examples do not prove live service, authorization or device playback, and do not replace integration tests for the host, app registry and real providers.

2026-11-27: introduced explicit package kinds, source compatibility, canonical entities and binding checks. Retained complete author metadata and the generic SDK. The coordinated runtime cutover removes old Baka/MusicFree executors, method aliases and page-number adapters. Existing LX scripts retain unchanged-source import and scoped execution compatibility, including explicit LX admission for obfuscated scripts. SPEC.md describes the strict dispatch and data-migration boundary.

Download integration transports an allowlist of explicit thrown `Error.code`
values. Only `quality_unavailable` allows quality fallback; parsing message text
would turn shared configuration/network failures into request storms. Native
QuickJS tests distinguish coded failures from identical uncoded messages.
