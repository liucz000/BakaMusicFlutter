# Contract design

The canonical [specification](../../docs/design/plugin-v2/CANONICAL_CONTRACT.md) defines package IDs, source protocol namespaces and entity ownership. JSON factories validate before creating private state; recursive snapshots detach caller data and reject cyclic graphs. Public metadata, lists and nested maps are immutable.

Entity identity includes provider ID, kind and typed raw ID. Safe integral numeric JSON values normalize to integers; strings remain distinct. No display name or resolver identity enters the entity reference. Binding validation rejects disabled/missing packages, duplicate package IDs, kind confusion, missing provider `media.prepare` and incompatible protocol declarations.

Validation is repeated at native and publication boundaries, with shared positive/negative vectors to expose drift. Provider-specific lyric and resolver protocols stay in independently updated JavaScript.

2026-11-27: separate public and internal plugin families. Application resolver binding admission accepts only the seven exact public `cc.baka.*` package IDs, matching source protocols and `media.prepare`; UI and bridge use the same policy. The native registry rejects unsupported bindings atomically, covering restored, disabled and lazily loaded packages. Internal `lyra.mesh.*` providers remain usable through their own media handlers. The reusable manifest/binding contract remains independent of the application's public-package policy. Historical public-label migrations target `cc.baka.*` without mapping internal providers by shared protocol or display label.

2026-11-27: introduced executable V2-only contracts; tested JSON boundaries, immutable metadata, raw ID normalization and explicit binding. Physical-device behavior and runtime cutover are outside this slice.

2026-11-27: removed plugin document extension/MIME gates. The same content parser recognizes subscription objects for local, pasted and remote imports, including BOM-prefixed JSON. Shared-document inbox selection reads content without consuming unrelated backup/audio documents. HTTP paths and queries are passed unchanged; a key ending in `.json` is data.
