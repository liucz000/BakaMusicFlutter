# Authoring contract design

The [canonical specification](../../docs/design/plugin-v2/CANONICAL_CONTRACT.md) is the target for the V2-only cutover. `contract.cjs` validates manifests, raw entity identity and exact bindings. `check.cjs` adds declared-handler and bounded-page checks. The checker evaluates trusted source in a Node VM for authoring; it is not a production plugin sandbox.

Full JSON metadata is preserved in frozen snapshots; non-JSON objects and cyclic/sparse structures are rejected. Shared Rust/Dart/Node vectors enforce cross-language identity agreement. Tests additionally pair a provider with a resolver and preserve provider ownership when resolving media or reporting resolver failure.

Types distinguish provider and resolver capabilities. `media.prepare` belongs to the provider so no source-specific conversion table is needed in Flutter. The fixture resolver only contacts `.invalid` endpoints via a fake SDK. These examples do not prove live service, authorization or device playback, and the current transitional runtime has not yet been removed.

2026-11-27: introduced explicit package kinds, source compatibility, canonical entities and binding checks. Retained complete author metadata and the generic SDK. Older compatibility implementation details remain recorded in SPEC.md until the coordinated runtime cutover.
