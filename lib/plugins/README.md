# Plugin contracts

User-facing source captions use `plugin_display_name.dart`, including collection
and search fallbacks, playback metadata and download filename templates. Names
come from the current installed manifest (also when disabled); missing names use
localized generic text. Resolver management compatibility labels show uppercase
codes for matching installed `cc.baka.<series>` main providers (also when disabled),
such as `QQ`, `WY` and `SODA`; mutable manifest names and other plugin families
do not appear in this summary. Keep package IDs/protocols for ownership and routing.
Logs and error messages retain diagnostic IDs. Active audio/video metadata follows
catalog changes without replacing real albums or changing playback identity.

`plugin_contract.dart` validates the target V2-only manifest, owned entity references and explicit provider/resolver bindings. It preserves complete immutable metadata and exact package identity so the client cannot route by an install URL or display name.

Rust's authoritative contract counterpart is `baka_core::plugin_contract`; the authoring checker and all three suites share `docs/design/plugin-v2/authoring/contract-vectors.json`. The application runtime uses this V2 contract.

The separate application policy in `plugin_binding_policy.dart` permits external resolver bindings for every direct `cc.baka.<series>` V2 provider that declares `media.prepare`, provided the resolver supports its exact declared `sourceId`. New series and source protocol versions require no application allowlist update. Nested package IDs, `lyra.mesh.*` and other namespaces use their own sources. Both the client controls and native registry enforce this boundary; a matching display name or protocol alone cannot grant eligibility. Historical public-label storage migration targets `cc.baka.*` only.

Plugin management uses the generic **解析插件** section for LX conversions and
native V2 resolvers. Both tabs and plugin cards carry icons; `lx-to-v2` conversion
metadata selects the historical LX graphic, while native V2 uses the extension
graphic. Legacy LX upgrade actions retain their specific names.

Use `PluginManifest.fromJson`, `EntityRef.fromJson` and `ResolverBinding.fromJson`, then validate bindings against the current enabled `PluginPackage` registry. Parse errors are `FormatException`. See [DESIGN.md](DESIGN.md) and the [canonical specification](../../docs/design/plugin-v2/CANONICAL_CONTRACT.md).

Run `flutter test test/plugins/plugin_contract_test.dart` and analyze `lib/plugins/plugin_contract.dart`. This module depends only on Dart libraries. It has no network, storage, playback or UI side effects.

Plugin/subscription imports identify content instead of file suffix or MIME. URL imports resolve relative subscription entries against the subscription URL; local/pasted subscriptions use absolute HTTP(S) entries. Android selection accepts all readable document types. Shared open-in documents are identified by the V2 marker or subscription structure. Existing byte limits and native V2 validation still apply.

Original LX scripts run unchanged in a parameterless function inside their own
QuickJS context, so top-level declarations can reuse LX API names. Compatibility
globals support indirect lookups without exposing Node or npm modules.
`updateAlert` is a nonblocking script announcement; successful initialization
still depends on the script sending `inited` and registering its request handler.

Current music providers expose an explicit **迁移数据** overflow action. Only a
different enabled provider with the same exact `sourceId` can receive data. The
bridge reuses the existing identity migration for library records, preferences,
download ownership, and native queue drafts; both installed plugins and their
settings remain unchanged. The user must confirm that business IDs correspond.
`plugins.dataMigration.pending.v2` pins the destination before crossing stores,
blocks overlapping pending moves, and is cleared only after queues complete.
Importing or restoring plugins never performs this move automatically.

The import panel also supports **Phone import** alongside link import. The
local-file entry remains below the tabs. Opening the phone tab creates a
five-minute Rust LAN receiver with a QR link; the phone sends an HTTP(S) plugin
or subscription URL. The receiving device explicitly approves download, reviews
metadata, then approves installation. Downloaded bytes and manifest snapshots
are retained for that confirmation; installation does not fetch the URL again.
Existing package identity, disabled state, variables and resolver bindings use
the ordinary LX/V2 import rules. A subscription preview installs atomically.

Dismissal, tab changes, backgrounding, expiry and workspace revocation stop the
receiver and cancel its downloads. The submitted URL stays out of UI state and
diagnostics; it enters ordinary installed source metadata only after confirmation.
See DESIGN.md for the network boundary and limits. Host tests cover native HTTP,
Flutter lifecycle/focus and native-backed bridge behavior; phone/car/TV device
and platform firewall verification remain separate.

Discovery pages display the installed provider's manifest name while requests
retain its package ID. Playlist categories accept grouped V2 pages and flat
tags carrying `group`/`category`; page-level `pinned` and per-tag `pinned: true`
both retain common-category shortcuts. Category pages merge before selection,
preserving provider metadata and numeric/string ID distinctions.
