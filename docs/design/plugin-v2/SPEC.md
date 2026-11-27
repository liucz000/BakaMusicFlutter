# QuickJS provider V2 contract

> 2026-11-27：后续设计改为完全移除旧运行时。新的身份、清单和显式解析器规范见 [CANONICAL_CONTRACT.md](CANONICAL_CONTRACT.md)。本文仍记录正在替换的过渡实现；其中保留 V1/LX、平台别名和位置参数适配的描述不是最终设计。契约代码已实现，应用整体切换尚未完成。

Implementation contract, 2026-11-26. This supersedes the execution-language and packaging suggestions in [PROPOSAL.md](PROPOSAL.md) for the implemented V2 path. V2 uses the existing Rust QuickJS host, with a new explicit provider contract. Wasm, Luau and dynamic Dart are not V2 execution targets. Existing MusicFree-style JS and LX scripts remain separate compatibility paths.

This document describes the implemented protocol and its limits. Defining a callable handler does not create a corresponding Flutter screen or prove playback on a device. In particular, recognition and account interaction still need product integration. Source-service availability, media decoding, operating-system policy and license authorization require independent verification.

## 1. Authoring and delivery

Deliver one UTF-8 JavaScript source file beginning with the exact first line `// @baka-provider 2`, followed by synchronous CommonJS exports. The marker selects the native V2 profile before source evaluation; the manifest is then validated. The lean profile does not load the V1 npm compatibility shim and does not expose `require`, Axios, `process` or `Buffer`:

```js
// @baka-provider 2
module.exports = {
  manifest: {
    apiVersion: 2,
    id: 'org.example.music',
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

Runnable examples, declarations and a dependency-free Node checker are in [plugins/v2](../../../plugins/v2/README.md). Both examples are authoring fixtures. Neither is a migrated or publicly usable music service.

Published providers must include a nonempty `manifest.author`; preserve original authors and contribution attribution during migration. `description`, `homepage`, `license`, `hints`, complete `userVariables` (including their help text), search/quality declarations and primary keys belong in the manifest when applicable. Do not invent missing provenance or drop metadata when changing the execution contract. The authoring types and publication checker enforce author attribution; the runtime remains able to load earlier V2 files without it for backward compatibility. Legacy `appVersion`/`cacheControl` metadata may be retained during migration, but this does not add new runtime semantics for those fields.

## 2. Invocation and shared entities

Native direct calls use `v2:<capability>` (for example `v2:search`) with one request object; dotted aliases are also accepted by the host. Every handler has `(request, sdk)` and can return a JSON-compatible value or a Promise of that value. All request objects below use named fields, without positional overloads. No generic native method invocation SDK is exposed to providers.

The transitional entity shape deliberately interoperates with the current player and catalog:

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

IDs may be strings or legacy numeric IDs. Preserve their type, source identity and all necessary provider fields on subsequent calls. Titles and display names are not identity. Avoid access tokens in persisted entity data. Do not assume every field listed above exists. Collection metadata can use `title`, `artist`, `artwork`, `description`, `worksNum`; artist entries can use `name` and `title`. `worksNum` is a source-reported count, not proof of a complete fetched snapshot.

This release does **not** implement the proposal's fully new `EntityRef`, typed variants, WIT/IDL or generated Rust/Dart schemas. V2 makes dispatch, pagination and SDK access explicit while preserving current media payload compatibility. Declarations document this transitional boundary instead of implying a schema migration already happened.

## 3. Pagination

Every paged capability returns:

```js
{ items: [], nextCursor: null, total: 0 }
```

`items` is mandatory. `nextCursor` is mandatory and is either a nonempty opaque string or `null` for the final page. `total` is optional and, when supplied, a nonnegative integer. `entity` may carry collection metadata alongside a members page. Do not return `isEnd`, `hasMore`, missing cursors or an empty-string cursor as a V2 end marker.

The host rejects pages containing more items than the requested `limit` (at most 100). Explicit imports verify consistent `total`, `revision`, `accountRevision` and `sourceRevision` when supplied; a final count that differs from `total` fails before commit. Successful account changes invalidate pending page results and saved legacy cursor mappings. Providers must bind their own opaque cursors to the account and source snapshot across separate direct calls.

Requests start with `cursor: null`; `limit` defaults to 30, and direct requests accept 1 through 100. A returned cursor is limited to 2048 UTF-8 bytes, requires a nonempty items page and cannot equal the request cursor. Bind cursors to query, entity, sort, account and source revision as appropriate. The host treats cursor text as opaque. A changed account/query needs a new pagination session. Do not return a prior cursor indefinitely, repeat the first page, retain unbounded page arrays or prefetch the entire collection to answer one page. The legacy adapter retains bounded cursor metadata; a long-idle/evicted session may need to restart at page one.

The current compatibility adapter translates sequential old page-number calls into cursors; it does not promise random access to an arbitrary unseen page. Collection browsing and complete import are different operations: a UI page is not a complete playlist snapshot. An importer must fetch and validate all pages before its existing atomic commit. A failed or interrupted fetch must not become a successful empty collection.

## 4. Complete capability map

Most discovery handlers receive `{tag?,cursor,limit}`; similar-track and search-suggestion requests are specified separately below. Requests for other groups appear below. `kind` uses existing `music`, `album`, `artist`, `sheet`, `lyric` names.

| Capability | Request | Result / responsibility | Previous API |
|---|---|---|---|
| `search` | `{query,kind,cursor,limit,context?}` | `Page<Entity>`; lyric search uses `kind:'lyric'`, keep optional matching context | `search` |
| `entities.get` | `{entity}` | completed entity or `null`; preserve provider fields | `getMusicInfo`, `getArtistInfo` |
| `collections.get` | `{entity}` | collection metadata or `null` | album/sheet/artist/chart metadata |
| `collections.members` | `{entity,kind,cursor,limit}` | `Page<Entity>`, optional `entity`; artist music/albums selected by `kind` | `getAlbumInfo`, `getMusicSheetInfo`, `getArtistWorks`, `getTopListDetail` |
| `discovery.charts` | discovery request | page of chart entities | `getTopLists` |
| `discovery.chartTags` | discovery request | page of chart category/tag data | chart group metadata |
| `discovery.playlistTags` | discovery request | page of playlist tag data | `getRecommendSheetTags` |
| `discovery.playlists` | discovery request | page of playlist entities, filtered by `tag` | `getRecommendSheetsByTag` |
| `discovery.hotSearch` | discovery request | page of search words/structured suggestions | `getHotSearch` and legacy aliases |
| `discovery.recommendations` | discovery request | page of recommended collection entities | source recommendation feed |
| `discovery.daily` | discovery request | page of account-dependent daily collection entities | `getDailyRecommendations` |
| `discovery.similar` | `{entity,cursor,limit}` | page of similar track entities | `getSimilarMusic` |
| `discovery.searchSuggestions` | `{query,cursor,limit}` | page of source-defined search suggestions | `getSearchSuggestions` |
| `media.resolve` | `{entity,quality}` | existing compatible audio source object or `null` | `getMediaSource` |
| `media.video` | `{entity,quality?}` | existing compatible video source object or `null` | `getMvSource` |
| `media.license` | `{payload}` | unchanged native Apple key/decryption callback result envelope | `getAppleMusicKey`, `__amHlsKeyCallback` |
| `lyrics.get` | `{entity}` | lyric text/document or `null` | `getLyric` |
| `comments.list` | `{entity,cursor,limit,sort?}` | page of comments, optional nested replies | `getMusicComments` |
| `links.resolve` | `{url}` | source-specific entity/collection reference JSON | `importMusicItem`, `importMusicSheet` link resolution |
| `links.share` | `{entity}` | external HTTP(S) URL or `null` | `getMusicDetailPageUrl` |
| `recognition.identify` | `{payload}` | source-specific JSON candidate response | `recognize` |
| `auth.login` | `{payload}` | source-specific JSON authentication result | new explicit account transport |
| `auth.callback` | `{payload}` | source-specific JSON callback result | new explicit account transport |
| `auth.logout` | `{payload}` | source-specific JSON logout result | new explicit account transport |
| `auth.status` | `{payload}` | source-specific JSON account state | new explicit account transport |

Capability names are case sensitive. There are no V2 hot-search aliases. Unsupported capabilities should be omitted, not advertised through successful empty stubs. `null` is meaningful only where documented. Distinguish a legitimate empty page from network, authentication and source failures by throwing an error for the latter.

### Search, discovery and accounts

Search retains old kind names so existing search consumers can use the V2 adapter. Return only matching kinds. Do not silently answer an artist search with tracks. Discovery tags and hot-search suggestion payloads remain compatible with existing consumers; V2 does not prescribe a new universal ranking model. Daily results must reflect the active account and must fail clearly when credentials are unavailable. The existing Flutter daily consumer additionally requires provider-authored `state:'ready'`, `sheetItem` collection metadata and a future `refreshAt` in Unix milliseconds, optionally `date`. Other existing states are `login_required`, `unconfigured`, `blocked`, `updating`. Keep these fields alongside `items/nextCursor`; the adapter preserves them rather than inventing account state or freshness. The fixture uses an explicitly artificial future deadline and fixture date. Do not present native source ordering as personalization.

The `auth` family provides explicitly callable protocol hooks with provider-specific payloads. It does not provide a browser, QR scanner, redirect server, credential vault, platform account UI or permission to capture account data. Providers must define and test their own payload/result schema. `sdk.settings` is a frozen host environment snapshot configured before source loading, not an automatically live account store. Read changing account state from storage/service during each invocation rather than closing over credentials during module evaluation.

### Media, qualities, download and MV

Audio source results keep current `url`, `headers`, `quality` and source-specific fields. The legacy adapter can supply `quality:null` when the caller has not selected a quality; choose a genuinely supported default and return the actual selected quality. Do not infer codec or bit depth from a display label. Return only genuinely available qualities; do not label a fallback as the requested higher quality. Preserve signed URLs and playback headers, and refresh expiring sources through the existing resolution path. Downloads reuse audio/video resolution; there is no V2 `downloadMusic` or `downloadMv` provider operation.

MV is `media.video`, distinct from audio, with video quality and extra source metadata retained. Its optional `quality` receives the existing native caller's requested quality; `null`/missing selects a genuine supported default. Do not invent a `videoQuality` request field. Video decoding, HDR and device playback require their own proof.

Apple HLS is a specialized existing native source path. `getAppleMusicKey` is **not** renamed to `auth.callback`: authentication callbacks and media key/decryption callbacks serve different purposes. The dedicated `media.license({payload},sdk)` handler bridges `getAppleMusicKey` and `__amHlsKeyCallback` without changing the native callback envelope. Preserve the native request payload and return the existing validated key/decryption result, rather than wrapping it in account state or a page. Native source descriptor validation, decryption and refresh remain application responsibilities. Declaring `media.resolve` alone cannot claim Apple parity. The full fixture returns an explicitly nonplayable marker, no fake key or decryption module. Actual authorized playback/seek/download and expired-key recovery require separate host/device evidence.

### Lyrics

Return actual lyric text, for example `{rawLrc:'[00:00.00]...',translation:'...',romanization:'...'}`; preserve additional existing format fields required by current lyric readers. Translation and romanization are part of the lyric result, not separate capabilities. URL-only results need verification against current consumers and should be fetched using native HTTP when actual text is required.

Source-specific lyric packet decoding, encryption protocols, translation/romanization extraction and service business rules belong in the independently replaceable provider source. For example, a provider owns its KRC/Kuwo packet rules and Kuwo ekey protocol, composing generic byte, compression and cryptographic primitives as needed. The host does not expose platform-specific lyric or ekey SDK methods. After the provider returns the lyric document, the application's Rust lyric pipeline retains shared format parsing, Baka repairs, duet/background-vocal rules and timeline calculations; Flutter paints, lays out and animates lyrics. A handler returning LRC alone does not establish TTML, encrypted formats or vocal-layout parity.

### Comments and recognition

Comment pages retain existing normalized comment fields, including identifiers, content, user metadata, timestamps, likes and optional replies. A returned reply tree does not guarantee every client renders it. Retain provider IDs needed for subsequent pages. Specify timestamp units when mapping your service instead of silently mixing seconds/milliseconds.

Recognition accepts an explicit provider-defined `payload`; define PCM format, sample rate, channels, byte representation and duration in that service's authoring documentation. Return candidates with usable source identity and confidence semantics if available. This host-level transport does not record microphone audio or create a recognition screen. The full example returns a deterministic fixture candidate and performs no fingerprinting.

### Import, sharing and synchronization

`links.resolve` resolves a URL/text into provider JSON; `links.share` generates a source detail URL. Resolve link identity before reading collection members. Resolve-and-fetch is not a plugin-owned local-library write. Native import/sync owns full traversal, ordering, deduplication, validation, cancellation and atomic commit. Do not claim revision-aware synchronization from a page count or use authentication failure as an empty snapshot. Legacy known-version/not-modified contracts require explicit adapter work if a source depends on them.

## 5. Native SDK

The only authoring surface is the `sdk` argument. It does not expose the V1 npm module loader.

| Operation | Arguments / result |
|---|---|
| `sdk.http.request(request)` | Promise of `{status,headers,body}` |
| HTTP request | `{url,method?,headers?,body?:string,bodyHex?:string,timeoutMs?,responseType?,maxRedirects?}`; `body` and `bodyHex` are mutually exclusive |
| HTTP body | `responseType:'json'` returns parsed JSON; `'text'` returns string; `'bytes'` returns hex string |
| `sdk.bytes.encode(value,encoding?)` | hex bytes from `utf8`/`utf-8` (default), `base64` or `hex` input |
| `sdk.bytes.decode(dataHex,encoding?)` | text using `utf8` (default) or a supported encoding label such as `gb18030`; `base64` returns base64 and `hex` returns normalized hex |
| `sdk.bytes.decompress(dataHex,format?)` | decompressed hex bytes; `zlib` only (default); output capped at 16 MiB |
| `sdk.text.decodeHtml(value)` | decoded HTML entities; does not parse a DOM |
| `sdk.crypto.hash(algorithm,dataHex)` | hex digest; `md5`, `sha1`, `sha256`, `sm3` |
| `sdk.crypto.hmacSha256(keyHex,dataHex)` | hex HMAC |
| `sdk.crypto.randomBytes(size)` | hex encoded random bytes |
| `sdk.crypto.aesEncrypt/aesDecrypt(options)` | hex bytes; `{mode,keyHex,ivHex?,dataHex,padding?}`; mode `cbc` or `ecb`, padding `pkcs7` (default) or `none` |
| `sdk.storage.get(key)` | Promise of string or `null` |
| `sdk.storage.set(key,value)` | Promise; value is string; serialize your JSON explicitly |
| `sdk.storage.remove(key)` | Promise |
| `sdk.settings` | frozen snapshot of the native-configured environment at provider load |
| `sdk.log.debug/info/warn/error(...)` | host diagnostic logging |

The lean runtime also supplies `URL`, `URLSearchParams`, `setTimeout` and `clearTimeout` for URL composition and cancellable timers. These are small runtime utilities, not a browser or Node environment. Byte encode/decode input is bounded to 16 MiB of decoded bytes; malformed hex/base64 and unsupported encodings fail. Text decoding replaces invalid sequences rather than promising strict validation. The checker uses Node implementations for authoring smoke checks; HTML entity behavior and native limits/errors require the Rust host tests.

Use hex only where the SDK explicitly expects hex. `hash('sha256','616263')` hashes bytes `abc`, not the text `616263`. HTTP response bytes likewise use hex. An HTTP status response must be checked; do not turn a 401 into a successful empty page. Keep request headers distinct from the headers needed to play the resolved media URL.

Storage is provider scoped through the existing host namespace. It is not a newly promised encrypted credential vault. Define schema/version and account-specific keys for your own stored state; await writes and removals. Avoid secrets in diagnostic logs, URLs, exception text and entities. The examples store only a nonsecret fixture flag.

Rust provides generic HTTP, byte/text conversion, compression, crypto and storage primitives. Source endpoints, signatures, encrypted packet framing, platform-specific protocols and business rules remain provider-owned JavaScript so a source update can repair them without rebuilding the app. No platform-specific SDK methods are promised. This choice is not a measured performance result. SDK narrowing is also not a claim of new native domain permissions or network sandbox enforcement. Existing native limits, cancellation and execution isolation are the authority. No additional manifest permissions should be inferred from a capabilities list.

## 6. Errors and validation

Manifest validation rejects invalid/unknown capability declarations and missing handlers; paged responses require explicit cursors. The Node checker validates shape and exercises fixture calls independently of QuickJS. It is not a secure JavaScript sandbox or a remote-service validator. Never run an untrusted file in the checker merely because it uses `node:vm`.

This implementation uses ordinary thrown handler errors. The proposal's richer `Unsupported`, `RateLimited(retryAfter)` and other typed-error transport is not yet an implemented SDK guarantee. Do not invent undocumented `sdk.errors.*` factories. Use useful sanitized errors for operational failures and `null`/empty final pages only for legitimate absent/empty results.

Keep host tests, Node fixture tests and actual product/device validation separate. Required author checks include first/next/final/empty pages, malformed and repeating cursors, changed account/query, missing media, real quality selection, HTTP error handling, expired URLs, storage reset, cancellation and replacement rollback. Recognizer, Apple HLS and authentication need additional tests specific to those integrations.

## 7. Compatibility and remaining scope

| Area | Implemented boundary / remaining responsibility |
|---|---|
| MusicFree V1 | Existing named methods/npm shims remain in compatibility runtime; do not import their conventions into V2 |
| LX | Existing event-driven `musicUrl` source replacement remains separate; an LX source does not supply a full catalog |
| Flutter UI | Existing feature calls can use the native V2-to-legacy adapter; capability availability is not evidence of complete feature UX |
| Desktop | This specification describes the Flutter Rust host; the desktop repository has not thereby acquired a V2 loader |
| Auth/recognition | Grouped transport exists; provider schema and product UI are separate work |
| Apple HLS | Dedicated `media.license` bridges native callback envelopes; real provider migration and playback evidence remain separate |
| Proposed normalized schemas | Existing compatible entity/media/lyrics payloads remain; no generated cross-language schema claim |
| Security/performance | No new permissions or measured speedup implied |

Native playback queue, local scanning, workspace switching, download paths, HPX/audio models, cloud backup and synchronization commits are application capabilities. Do not expose the application's internal `__*` dispatch surface as provider SDK methods. Product copy should describe source functionality without internal API names or implementation provenance.

## 8. Provider migration inventory

See [SOURCE_INVENTORY.md](../../../plugins/v2/SOURCE_INVENTORY.md) for the locally accessible real source inventory, license boundary and migration gates. Nothing in the examples rewrites or redistributes those providers. Accessible source is not permission to redistribute embedded endpoint credentials or third-party code.
