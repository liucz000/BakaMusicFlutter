# V2-only cutover plan

Status: strict V2 runtime, native helpers, Flutter integration and primary providers implemented and locally verified. LyraMesh secondary source alignment is being validated in its own repository.
This plan replaces the compatibility direction in complete-plugin-v2.

## Frozen contract
- Every package declares apiVersion=2, kind=provider|resolver, stable reverse-domain id (ASCII <=128), name, author, semantic version and capabilities. No URL/name/installation-generated identity.
- A provider declares sourceId (lowercase ASCII protocol namespace <=64). A resolver declares nonempty unique sources. These are protocol compatibility declarations, never alternate package routing IDs.
- Provider entity ownership is (providerId, entity kind, raw JSON scalar id). Raw string and numeric IDs remain different. Display metadata and changing transport endpoints never change ownership.
- A provider may declare media.prepare to produce provider-owned resolver context. Resolvers only expose media.resolve/media.video/media.license; cannot replace search, collections, lyrics or entity identity.
- Explicit binding is providerId -> resolverId. Both must be enabled, the kinds must match, and the resolver sources must contain the provider sourceId. Reject wrong kinds, incompatible or missing packages. No display-name inference, global LX singleton or silent provider substitution.
- A failed selected resolver is a failure of that request, not permission to switch identity or resolver. Removing/disabling a bound package requires an explicit binding-state transition.
- Install/update compares the evaluated manifest id before publishing any registry, storage or lazy snapshot. Same ID replaces the package atomically; changing ID is another package. Locator changes are not identity changes.
- Keep full metadata, authors, hints, variables and provider-owned lyric/ekey logic. Generic SDK primitives remain native.
- Persisted legacy user data receives a one-time, versioned conversion with an explicit unambiguous mapping. Unresolved references remain unavailable and recoverable; do not infer from names at playback time or silently merge/delete records.
- No V1/MusicFree/LX event script execution remains at final cutover. Shared HTTP/workspace/cancellation/lyric core code is retained under accurate names.

## Dependency order and ownership
1. Executable identity/manifest/binding contract: Rust core, matching authoring validation, types, fixtures and tests. Document design vs currently running behavior explicitly.
2. Host becomes strict V2-only: replace facade and positional adapter with named capability dispatch; remove npm, DOM and LX event runtime. Preserve timeouts, cancellation, scoped state, generic transport and primitive SDK. Replace old tests with native V2 regressions, not wholesale test deletion.
3. FFI registry uses manifest IDs and named requests; explicit binding owns media resolution. Rewrite metadata/lyric/source/discovery/import helpers and lazy/update transaction tests. Rename shared LX network transport without removing workspace guards.
4. Flutter registry, entities, playback, playlist import/sync, caches, backup and settings adopt exact provider identity and direct cursor requests; persist bindings and one-time migration. Verify retained user data and update rollback. Never derive routes from names, URL or enabled resolver.
5. Main repo D:/Github/Music/baka-plugins: rewrite all seven tracked providers (am/wy/qq/kg/kw/mg/bilibili), source delivery/injection, subscription metadata and landing docs. Preserve actual source protocols and authors. No alternate V1 channel. Lyra is a secondary deployment to align after the primary contract.
6. Remove remaining compatibility code, dependencies, symbols, docs and Android build markers; native/Dart/authoring suites, arm64 native rebuild and APK validation. Keep physical-device and live-source proof separate. Commit coherent verified slices, archive completed tasks; no push without request.

## Current slice
Steps 1-6 are implemented. Final verification: Rust 582 passed/23 ignored; Flutter 2423 passed/12 skipped; analysis has no errors or warnings. Android arm64 native library and release APK rebuilt; ZIP contains only arm64-v8a. No device playback or new live-source evidence. Primary seven-provider rewrite is 49cf879. Recognition/account product journeys remain explicitly outside the completed execution/identity cutover.

## Deferred
Standalone download task-admission/generation/scheduler P0 remains deferred by user. Shorter provider IDs alone do not prove raw entity/task IDs are bounded.

## Validation
Use shared manifest/binding fixtures across Rust and Node; reject malformed IDs, missing author/kind, duplicate sources/capabilities, provider/resolver confusion, incompatible or disabled bindings, and unrelated metadata-based identity. Retain typed raw IDs. Review changes locally; external Claude calls are forbidden.

## Active cutover ABI (implementation layer)

- Host public execution remains call_entry(capability, &[single request object]) for Rust ABI convenience; only declared canonical capability names accepted. No v2: prefix or old method aliases. Application __ operations stay outside plugin contract.
- Keep PluginHost::new/new_with_network; all profiles are lean. Keep load_v2_script only for package loading; shared core validates complete manifest and declared handler registry. Expose manifest as validated JSON getter; no legacy facade/method placeholders.
- FFI baka_restore_plugins input {plugins:[{id,name,source,srcUrl,variables,enabled,metadata?,lazySnapshot?}],bindings:[{providerId,resolverId}],activation:{import? {id,isNew},toggle? {id,enabled}} ,workspacePermit?}. Descriptor enabled is bool; variables is JSON object. No platform descriptor or kind auto/native/lx selection. Response {plugins,catalog,bindings}. Metadata uses canonical id,kind,sourceId/sources,displayName and manifest/capabilities; no platform/providerId/method aliases.
- FFI new app operation __pluginInspect takes [{source,variables?}] and returns validated manifest in a disposable lean host without persistent storage. No registry publication. Fresh import obtains exact id from evaluated manifest. Updates reject changed id before publication.
- App plugin calls preserve existing {args:[request],workspacePermit} native envelope but args must be one named object; entry equals canonical capability. __ operations remain app internals. __pluginNetwork retains generic transport configuration; __lxUpdates and old event update flows are removed.
- New explicit bindings are registry transaction input/output. Resolution/preparation must retain immutable provider entity ownership. Core binding validation applies to enabled packages. Disabled/missing/removed binding state is surfaced, not silently rebound. Unbound provider resolves itself. Resolver context calls provider media.prepare then bound resolver media.resolve with providerId/sourceId/entity/quality/context. No fallback across provider packages.
- Primary package IDs fixed org.bakamusic.{am,wy,qq,kg,kw,mg,bilibili}; sourceId namespaced protocols {am,wy,qq,kg,kw,mg,bilibili}.v1. Provider source-specific protocol logic remains JavaScript.
