# Plugin contracts

`plugin_contract.dart` validates the target V2-only manifest, owned entity references and explicit provider/resolver bindings. It preserves complete immutable metadata and exact package identity so the client cannot route by an install URL or display name.

These contracts are staged before runtime and persisted-registry replacement; they do not activate the new plugin system. Rust's authoritative counterpart is `baka_core::plugin_contract`; the authoring checker and all three suites share `plugins/v2/contract-vectors.json`.

Use `PluginManifest.fromJson`, `EntityRef.fromJson` and `ResolverBinding.fromJson`, then validate bindings against the current enabled `PluginPackage` registry. Parse errors are `FormatException`. See [DESIGN.md](DESIGN.md) and the [canonical specification](../../docs/design/plugin-v2/CANONICAL_CONTRACT.md).

Run `flutter test test/plugins/plugin_contract_test.dart` and analyze `lib/plugins/plugin_contract.dart`. This module depends only on Dart libraries. It has no network, storage, playback or UI side effects.
