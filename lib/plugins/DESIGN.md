# Contract design

The canonical [specification](../../docs/design/plugin-v2/CANONICAL_CONTRACT.md) defines package IDs, source protocol namespaces and entity ownership. JSON factories validate before creating private state; recursive snapshots detach caller data and reject cyclic graphs. Public metadata, lists and nested maps are immutable.

Entity identity includes provider ID, kind and typed raw ID. Safe integral numeric JSON values normalize to integers; strings remain distinct. No display name or resolver identity enters the entity reference. Binding validation rejects disabled/missing packages, duplicate package IDs, kind confusion, missing provider `media.prepare` and incompatible protocol declarations.

Validation is repeated at native and publication boundaries, with shared positive/negative vectors to expose drift. Provider-specific lyric and resolver protocols stay in independently updated JavaScript. This module intentionally has no installer, migration or legacy-runtime compatibility layer. Its contract must be integrated with those replacement paths before claiming system completion.

2026-11-27: introduced executable V2-only contracts; tested JSON boundaries, immutable metadata, raw ID normalization and explicit binding. Physical-device behavior and runtime cutover are outside this slice.
