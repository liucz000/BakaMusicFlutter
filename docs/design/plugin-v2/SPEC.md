# QuickJS provider V2 contract

Implementation contract, 2026-11-27. QuickJS V2 is the only plugin execution profile. Package identity, immutable metadata, typed entity references and explicit resolver bindings are defined in [CANONICAL_CONTRACT.md](CANONICAL_CONTRACT.md). This supersedes the execution-language/compatibility suggestions in [PROPOSAL.md](PROPOSAL.md).

The host, native dispatch, Flutter registry and main provider repository have been switched to this contract. Local cutover validation passed: Rust 582 tests (23 ignored), Flutter 2423 tests (12 skipped), analysis without errors/warnings, and an arm64-only Android release APK. This does not establish production deployment, live-source availability or device playback.

This document describes the implemented protocol and its limits. Defining a callable handler does not create a corresponding Flutter screen or prove playback on a device. In particular, recognition and account interaction still need product integration. Source-service availability, media decoding, operating-system policy and license authorization require independent verification.

## 1. Authoring and delivery

Deliver one UTF-8 JavaScript source file beginning with the exact first line `// @baka-provider 2`, followed by synchronous CommonJS exports. The marker selects the native V2 profile before source evaluation; the manifest is then validated. The lean profile does not load the V1 npm compatibility shim and does not expose `require`, Axios, `process` or `Buffer`:

```js
// @baka-provider 2
module.exports = {
  manifest: {
    apiVersion: 2,
    id: 'org.example.music',
    kind: 'provider',
    sourceId: 'example.v1',
    name: 'Example Music',
    author: 'Original author / maintainer',
    version: '1.0.0',
    capabilities: ['search'],
  },
  handlers: {
    async search(request, sdk) {
      return { items: [], nextCursor: null };
    },
  },
};
```

The manifest identifies the provider independently of its display name. Use a reverse-domain id: lowercase ASCII letters/digits/hyphens in each segment, each segment starting with a letter, at least two segments, maximum 128 characters. Name must be nonempty and at most 128 characters. Keep `id` stable through renames and updates; change `version` using semantic versioning. Declare only working capabilities and provide the matching handler. `search` is directly inside `handlers`; other handlers use nested groups, for example `handlers.media.resolve`. A function named `handlers['media.resolve']` is not that grouped handler.

The downloadable artifact is source JavaScript, independently replaceable through the application's existing installation/update pipeline. Do not distribute QuickJS bytecode tied to an engine/app version. JavaScript source updates do not require rebuilding the application. They cannot add unavailable native SDK operations. Existing activation, validation and rollback remain host responsibilities; source metadata is not a signature or authenticity proof.

Do not use `require`, npm imports, native ESM syntax, Node filesystem/process APIs, browser DOM APIs or the V1 Axios/CryptoJS compatibility modules. TypeScript declarations are editor/development support; the app loads JavaScript. Bundle your own small dependency-free helpers into the source file when needed. Do not bundle a new application framework for parsing, lyric repair or rendering.

Runnable examples, declarations and a dependency-free Node checker are in [authoring kit](authoring/README.md). Both examples are authoring fixtures. Neither is a migrated or publicly usable music service.

Published providers must include a nonempty `manifest.author`; preserve original authors and contribution attribution during migration. `description`, `homepage`, `license`, `hints`, complete `userVariables` (including their help text), search/quality declarations and primary keys belong in the manifest when applicable. Do not invent missing provenance or drop metadata when changing the execution contract. The native runtime, Dart contract and publication checker all require author attribution, package kind and the appropriate source declaration. A resolver declares compatible `sources` instead of `sourceId`. Legacy `appVersion`/`cacheControl` metadata may be retained during migration, but this does not add new runtime semantics for those fields.

## 2. Invocation and shared entities

Native direct calls use the exact capability name, for example `search` or `media.resolve`, and one request object. Prefixes, method aliases and positional plugin calls are rejected. Every handler has `(request, sdk)` and can return a JSON-compatible value or a Promise of that value. All request objects below use named fields, without positional overloads. No generic native method invocation SDK is exposed to providers.

Entity payloads retain provider-owned fields needed by the player and catalog:

```js
{
  id: 'provider-owned-id', type: 'music', title: 'Song',
  artist: 'Artist / Guest', album: 'Album',
  artwork: 'https://cdn.example.invalid/cover.jpg',
  duration: 180.5, // seconds
  albumId: 'album-id', mv: 'video-id',
  qualities: { '320k': { size: 1234567 }, flac: { hash: 'opaque-id' } },
  providerData: { resourceId: 'opaque-resource-id' },
}
```

IDs are nonempty strings or safe integral JSON numbers; numeric `7` and string `"7"` have different identities. Preserve their type, source identity and all necessary provider fields on subsequent calls. Titles and display names are not identity. Avoid access tokens in persisted entity data. Do not assume every field listed above exists. Collection metadata can use `title`, `artist`, `artwork`, `description`, `worksNum`; artist entries can use `name` and `title`. `worksNum` is a source-reported count, not proof of a complete fetched snapshot.

Entity ownership is `{providerId,kind,id}`. The app's existing `Track.platform` storage field contains the exact canonical provider package ID. It is never a display name, resolver ID, URL-derived installation ID or routing alias. See the canonical contract for validation and numeric limits. Payload schemas remain provider-extensible; declaring this reference does not imply a generated WIT/IDL schema.

## 3. Pagination

Every paged capability returns:

```js
{ items: [], nextCursor: null, total: 0 }
```

`items` is mandatory. `nextCursor` is mandatory and is either a nonempty opaque string or `null` for the final page. `total` is optional and, when supplied, a nonnegative integer. `entity` may carry collection metadata alongside a members page. Do not return `isEnd`, `hasMore`, missing cursors or an empty-string cursor as a V2 end marker.

The host rejects pages containing more items than the requested `limit` (at most 100). Explicit imports verify consistent `total`, `revision`, `accountRevision` and `sourceRevision` when supplied; a final count that differs from `total` fails before commit. Successful account changes retire pending page results; registry/context changes invalidate app-side discovery caches. Providers must bind their own opaque cursors to the account and source snapshot across separate direct calls.

Requests start with `cursor: null`; `limit` defaults to 30, and direct requests accept 1 through 100. A returned cursor is limited to 2048 UTF-8 bytes, requires a nonempty items page and cannot equal the request cursor. Bind cursors to query, entity, sort, account and source revision as appropriate. The host treats cursor text as opaque. A changed account/query needs a new pagination session. Do not return a prior cursor indefinitely, repeat the first page, retain unbounded page arrays or prefetch the entire collection to answer one page.

Collection browsing passes the returned opaque cursor directly and loads one bounded page. Complete imports traverse and validate every page before atomic publication. A failed or interrupted fetch must not become a successful empty collection. Chart directories, chart members, playlists, artist songs/albums and comments all use this same cursor contract; no page-number translation cache remains.

## 4. Complete capability map

Most discovery handlers receive `{tag?,cursor,limit}`; similar-track and search-suggestion requests are specified separately below. Requests for other groups appear below. `kind` uses existing `music`, `album`, `artist`, `sheet`, `lyric` names.

| Capability | Request | Result / responsibility |
|---|---|---|
| `search` | `{query,kind,cursor,limit,context?}` | `Page<Entity>`; lyric search uses `kind:'lyric'`, keep optional matching context |
| `entities.get` | `{entity}` | completed entity or `null`; preserve provider fields |
| `collections.get` | `{entity}` | collection metadata or `null` |
| `collections.members` | `{entity,kind,cursor,limit}` | `Page<Entity>`, optional `entity`; artist music/albums selected by `kind` |
| `discovery.charts` | discovery request | page of chart entities |
| `discovery.chartTags` | discovery request | page of chart category/tag data |
| `discovery.playlistTags` | discovery request | page of playlist tag data |
| `discovery.playlists` | discovery request | page of playlist entities, filtered by `tag` |
| `discovery.hotSearch` | discovery request | page of search words/structured suggestions |
| `discovery.recommendations` | discovery request | page of recommended collection entities |
| `discovery.daily` | discovery request | page of account-dependent daily collection entities |
| `discovery.similar` | `{entity,cursor,limit}` | page of similar track entities |
| `discovery.searchSuggestions` | `{query,cursor,limit}` | page of source-defined search suggestions |
| `media.prepare` | `{entity,quality}` | provider-owned JSON context for an explicitly bound resolver |
| `media.resolve` | `{entity,quality}` | existing compatible audio source object or `null` |
| `media.video` | `{entity,quality?}` | existing compatible video source object or `null` |
| `media.license` | `{payload}` | unchanged native Apple key/decryption callback result envelope |
| `lyrics.get` | `{entity}` | lyric text/document or `null` |
| `comments.list` | `{entity,cursor,limit,sort?}` | page of comments, optional nested replies |
| `links.resolve` | `{url}` | source-specific entity/collection reference JSON |
| `links.share` | `{entity}` | external HTTP(S) URL or `null` |
| `recognition.identify` | `{payload}` | source-specific JSON candidate response |
| `auth.login` | `{payload}` | source-specific JSON authentication result |
| `auth.callback` | `{payload}` | source-specific JSON callback result |
| `auth.logout` | `{payload}` | source-specific JSON logout result |
| `auth.status` | `{payload}` | source-specific JSON account state |

Capability names are case sensitive. There are no V2 hot-search aliases. Unsupported capabilities should be omitted, not advertised through successful empty stubs. `null` is meaningful only where documented. Distinguish a legitimate empty page from network, authentication and source failures by throwing an error for the latter.

### Search, discovery and accounts

Search uses the declared `music`, `album`, `artist`, `sheet` and `lyric` kinds. Return only matching kinds. Do not silently answer an artist search with tracks. Discovery tags and hot-search suggestion payloads remain compatible with existing consumers; V2 does not prescribe a new universal ranking model. Daily results must reflect the active account and must fail clearly when credentials are unavailable. The existing Flutter daily consumer additionally requires provider-authored `state:'ready'`, `sheetItem` collection metadata and a future `refreshAt` in Unix milliseconds, optionally `date`. Other existing states are `login_required`, `unconfigured`, `blocked`, `updating`. Keep these fields alongside `items/nextCursor`; the client preserves them rather than inventing account state or freshness. The fixture uses an explicitly artificial future deadline and fixture date. Do not present native source ordering as personalization.

The `auth` family provides explicitly callable protocol hooks with provider-specific payloads. It does not provide a browser, QR scanner, redirect server, credential vault, platform account UI or permission to capture account data. Providers must define and test their own payload/result schema. `sdk.settings` is a frozen host environment snapshot configured before source loading, not an automatically live account store. Read changing account state from storage/service during each invocation rather than closing over credentials during module evaluation.

### Media, qualities, download and MV

Audio source results keep current `url`, `headers`, `quality` and source-specific fields. A caller can supply `quality:null` when it has not selected a quality; choose a genuinely supported default and return the actual selected quality. Do not infer codec or bit depth from a display label. Return only genuinely available qualities; do not label a fallback as the requested higher quality. Preserve signed URLs and playback headers, and refresh expiring sources through the existing resolution path. Downloads reuse audio/video resolution; there is no V2 `downloadMusic` or `downloadMv` provider operation.

MV is `media.video`, distinct from audio, with video quality and extra source metadata retained. Its optional `quality` receives the existing native caller's requested quality; `null`/missing selects a genuine supported default. Do not invent a `videoQuality` request field. Video decoding, HDR and device playback require their own proof.

Apple HLS is a specialized existing native source path. `getAppleMusicKey` is **not** renamed to `auth.callback`: authentication callbacks and media key/decryption callbacks serve different purposes. The dedicated `media.license({payload},sdk)` handler bridges `getAppleMusicKey` and `__amHlsKeyCallback` without changing the native callback envelope. Preserve the native request payload and return the existing validated key/decryption result, rather than wrapping it in account state or a page. Native source descriptor validation, decryption and refresh remain application responsibilities. Declaring `media.resolve` alone cannot claim Apple parity. The full fixture returns an explicitly nonplayable marker, no fake key or decryption module. Actual authorized playback/seek/download and expired-key recovery require separate host/device evidence.

### Lyrics

Return actual lyric text, for example `{rawLrc:'[00:00.00]...',translation:'...',romanization:'...'}`; preserve additional existing format fields required by current lyric readers. Translation and romanization are part of the lyric result, not separate capabilities. URL-only results need verification against current consumers and should be fetched using native HTTP when actual text is required.

Source-specific lyric packet decoding, encryption protocols, translation/romanization extraction and service business rules belong in the independently replaceable provider source. For example, a provider owns its KRC/Kuwo packet rules and Kuwo ekey protocol, composing generic byte, compression and cryptographic primitives as needed. The host does not expose platform-specific lyric or ekey SDK methods. After the provider returns the lyric document, the application's Rust lyric pipeline retains shared format parsing, Baka repairs, duet/background-vocal rules and timeline calculations; Flutter paints, lays out and animates lyrics. A handler returning LRC alone does not establish TTML, encrypted formats or vocal-layout parity.

### Comments and recognition

Comment pages retain identifiers, content, user metadata, timestamps, likes, optional replies and `quote`. Image attachments use `images:[{url,thumbnailUrl?,width?,height?}]`; `url` identifies the original HTTP(S) image, optional `thumbnailUrl` identifies a preview, and positive dimensions describe the original. URL strings in `images` are also accepted for compatibility. Providers map service-specific image fields into this shape, including nested replies/quotes; the client does not guess provider payloads. Image-only comments are valid. Shared Rust normalization preserves ordered unique images, rejects invalid/local/credential-bearing image references, and keeps valid text when an attachment is invalid. Flutter displays attachments and opens originals through the shared workspace-aware artwork transport. Retain provider IDs needed for subsequent pages. Specify timestamp units when mapping your service instead of silently mixing seconds/milliseconds.

Recognition accepts an explicit provider-defined `payload`; define PCM format, sample rate, channels, byte representation and duration in that service's authoring documentation. Return candidates with usable source identity and confidence semantics if available. This host-level transport does not record microphone audio or create a recognition screen. The full example returns a deterministic fixture candidate and performs no fingerprinting.

### Import, sharing and synchronization

`links.resolve` resolves a URL/text into provider JSON; `links.share` generates a source detail URL. Resolve link identity before reading collection members. Resolve-and-fetch is not a plugin-owned local-library write. Native import/sync owns full traversal, ordering, deduplication, validation, cancellation and atomic commit. Do not claim revision-aware synchronization from a page count or use authentication failure as an empty snapshot. Snapshot revisions must be explicitly returned and validated; source failure never means a successful unchanged snapshot.

## 5. Native SDK

The only authoring surface is the `sdk` argument. It does not expose the V1 npm module loader.

| Operation | Arguments / result |
|---|---|
| `sdk.http.request(request)` | Promise of `{status,headers,body}` |
| HTTP request | `{url,method?,headers?,body?:string,bodyHex?:string,timeoutMs?,responseType?,maxRedirects?}`; `body` and `bodyHex` are mutually exclusive |
| HTTP body | `responseType:'json'` returns parsed JSON; `'text'` returns string; `'bytes'` returns hex string |
| `sdk.bytes.encode(value,encoding?)` | hex bytes from `utf8`/`utf-8` (default), `base64` or `hex` input |
| `sdk.bytes.decode(dataHex,encoding?)` | text using `utf8` (default) or a supported encoding label such as `gb18030`; `base64` returns base64 and `hex` returns normalized hex |
| `sdk.bytes.compress(dataHex,format?)` | compressed hex bytes; `zlib` only (default); input/output capped at 32 MiB |
| `sdk.bytes.decompress(dataHex,format?)` | decompressed hex bytes; `zlib` only (default); input/output capped at 32 MiB |
| `sdk.text.decodeHtml(value)` | decoded HTML entities; does not parse a DOM |
| `sdk.crypto.hash(algorithm,dataHex)` | hex digest; `md5`, `sha1`, `sha256`, `sm3` |
| `sdk.crypto.hmacSha256(keyHex,dataHex)` | hex HMAC |
| `sdk.crypto.randomBytes(size)` | hex encoded random bytes |
| `sdk.crypto.aesEncrypt/aesDecrypt(options)` | hex bytes; `{mode,keyHex,ivHex?,dataHex,padding?}`; mode `cbc` or `ecb`, padding `pkcs7` (default) or `none` |
| `sdk.storage.get(key)` | Promise of string or `null` |
| `sdk.storage.set(key,value)` | Promise; value is string; serialize your JSON explicitly |
| `sdk.storage.remove(key)` | Promise |
| `sdk.limits` | frozen byte ceilings: `sourceBytes` (10 MiB), `httpResponseBytes` (32 MiB), `storageBytes` (20 MiB), `byteOperationBytes` (32 MiB), `memoryBytes` (256 MiB); absent in older clients |
| `sdk.settings` | frozen snapshot of the native-configured environment at provider load |
| `sdk.log.debug/info/warn/error(...)` | host diagnostic logging |

The lean runtime also supplies `URL`, `URLSearchParams`, `setTimeout` and `clearTimeout` for URL composition and cancellable timers. These are small runtime utilities, not a browser or Node environment. Byte encode/decode input is bounded to 32 MiB of decoded bytes; malformed hex/base64 and unsupported encodings fail. Text decoding replaces invalid sequences rather than promising strict validation. The checker uses Node implementations for authoring smoke checks; HTML entity behavior and native limits/errors require the Rust host tests.

Use hex only where the SDK explicitly expects hex. `hash('sha256','616263')` hashes bytes `abc`, not the text `616263`. HTTP response bytes likewise use hex. An HTTP status response must be checked; do not turn a 401 into a successful empty page. Keep request headers distinct from the headers needed to play the resolved media URL.

Storage is provider scoped through the existing host namespace. It is not a newly promised encrypted credential vault. Define schema/version and account-specific keys for your own stored state; await writes and removals. Avoid secrets in diagnostic logs, URLs, exception text and entities. The examples store only a nonsecret fixture flag.

Rust provides generic HTTP, byte/text conversion, compression, crypto and storage primitives. Source endpoints, signatures, encrypted packet framing, platform-specific protocols and business rules remain provider-owned JavaScript so a source update can repair them without rebuilding the app. No platform-specific SDK methods are promised. This choice is not a measured performance result. SDK narrowing is also not a claim of new native domain permissions or network sandbox enforcement. Existing native limits, cancellation and execution isolation are the authority. No additional manifest permissions should be inferred from a capabilities list.

## 6. Errors and validation

Manifest validation rejects invalid/unknown capability declarations and missing handlers; paged responses require explicit cursors. The Node checker validates shape and exercises fixture calls independently of QuickJS. It is not a secure JavaScript sandbox or a remote-service validator. Never run an untrusted file in the checker merely because it uses `node:vm`.

Handlers throw ordinary `Error` objects. An optional `error.code` now transports
these exact codes through QuickJS: `quality_unavailable`, `track_unavailable`,
`authentication_required`, `permission_denied`, `rate_limited`,
`temporary_unavailable`, `signature_expired`. For example:

```js
throw Object.assign(new Error('Requested quality is unavailable'), {
  code: 'quality_unavailable'
});
```

Only a proven `quality_unavailable` permits download quality fallback. Generic
error text, HTTP/auth failures and unknown codes cannot trigger a sequence of
quality attempts. The coordinator applies persisted finite backoff to explicit
temporary/rate-limit failures and dependency blocking to authentication failures.
No `sdk.errors.*` factory or arbitrary `retryAfter` transport is promised. Keep
secrets out of messages, and use `null`/empty pages only for legitimate absence.

Keep host tests, Node fixture tests and actual product/device validation separate. Required author checks include first/next/final/empty pages, malformed and repeating cursors, changed account/query, missing media, real quality selection, HTTP error handling, expired URLs, storage reset, cancellation and replacement rollback. Recognizer, Apple HLS and authentication need additional tests specific to those integrations.

## 7. Registry, binding and data cutover

`plugins.registry.v2` persists `{version:2,plugins,bindings}`. Native registry descriptors carry exact declared `id`, source, object metadata/variables and boolean enabled state. Flutter keeps its UI/persisted descriptor rows as string maps and converts the booleans/JSON fields before crossing the native boundary; that representation adds no alternate identity or routing rules. Updating the same package preserves its identity across URL, filename and display-name changes. A configured update URL returning a different ID is rejected. Invalid registry restoration is atomic; it does not silently enable a subset. Native lazy snapshots are versioned and bind to the new ABI and manifest.

A provider binds to one enabled compatible resolver using `{providerId,resolverId}`. Different providers may use different resolvers. Audio, video, video companion audio, quality selection, Apple license callbacks and downloads route through the same explicit selection. Binding invokes the original provider's `media.prepare`, then the resolver's declared media capability with `{providerId,sourceId,entity,quality,context}`. No binding uses the provider's own media handler. Resolver failure never triggers another provider or resolver. Collection, lyric and entity ownership stay with the original provider.

The local library schema is version 6. Typed keys retain numeric/string IDs separately. A versioned one-time data migration uses saved old metadata and unambiguous known primary-provider mappings; it is never consulted by playback routing. It preserves originals in database/preference backups, aborts conflicting owner changes and leaves unknown or ambiguous records recoverable. Already lost records cannot be recreated. Imported backups and offline records without a uniquely established mapping need explicit recovery; there is no universal name-based remapping promise.

Old Baka/MusicFree/V1 executors, npm/DOM compatibility, global LX selection, platform-name aliases and positional plugin APIs are removed. Existing LX scripts, including obfuscated scripts, remain directly importable without rewriting through Auto / V2 / LX admission. Their original source runs inside a scoped compatibility wrapper in the V2 host; ordinary V2 packages receive no LX globals. Keep initialization, source preservation, identity, settings, disabled state, updates and explicit bindings covered as described in [UPGRADE_RECOVERY.md](UPGRADE_RECOVERY.md). Historical backup-file readers and one-time user-data conversion are storage recovery paths, not script runtimes. Source-service SDK operations stay generic; provider-specific lyric packets and ekey logic stay independently updatable in the provider.

The [unified download design](DOWNLOADS.md) is being implemented. Independent job
IDs, string generations, native durable admission/scheduling and audio validator
manifests are connected; [implementation status](DOWNLOAD_IMPLEMENTATION.md)
records remaining recovery and release gates. Stable IDs alone do not close P0.
Recognition/auth still require corresponding product/account/device validation.
Capabilities do not establish permissions, remote uptime or measured performance.

Native playback queue, local scanning, workspace switching, download paths, HPX/audio models, cloud backup and synchronization commits are application capabilities. Do not expose the application's internal `__*` dispatch surface as provider SDK methods. Product copy should describe source functionality without internal API names or implementation provenance.

## 8. Provider migration inventory

See [SOURCE_INVENTORY.md](authoring/SOURCE_INVENTORY.md) for the locally accessible real source inventory, license boundary and migration gates. Authoring examples are synthetic. The seven primary providers have their own V2 implementations and attribution in the main baka-plugins repository. Accessible source is not permission to redistribute embedded endpoint credentials or third-party code.
