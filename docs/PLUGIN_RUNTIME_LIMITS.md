# Client and plugin limits audit — 2026-11-29

Scope: current checked-out Flutter/Rust client, internal LyraMesh templates and public baka-plugins V2 templates. This inventory includes the subsequent user-requested capacity rebalance. Boundary tests verify the updated host and source paths; this is not a device/storage-capacity benchmark. The custom V1 offline foundation request remains deferred. MiB means 1024² bytes; GiB means 1024³ bytes.

## Host limits shared by V2 providers

| Scope | Current restriction | Consequence / source |
| --- | --- | --- |
| Plugin HTTP response | 32 MiB per response, checked against declared length and streamed bytes, read fully into native memory before returning to JS | Applies to text/JSON/bytes, not the native music downloader. `rust/crates/baka-plugin-host/src/shim/http.rs:299–317` |
| HTTP timing / redirects | Default20s; positive requested timeout capped at60s;0uses default; redirects capped at10 | Request timeout does not extend the caller's execution budget. `shim/http.rs:21–23,227–231` |
| JavaScript heap / stack | 256 MiB heap and2 MiB stack per plugin runtime | JSON parsing, UTF-8/hex and serialization copies can exhaust heap depending on payload shape and retained values; the byte ceiling is not a guarantee that every payload fits in memory. `host.rs:25–30,151–153` |
| Handler execution | Default30s JS execution deadline; native callers can provide another budget | This is not a universal30s wall-clock promise cancellation rule; caller deadlines and HTTP waits are additional constraints. `host.rs:427–444`; media/metadata entry budgets differ. |
| Plugin string storage | 20 MiB per plugin ID, aggregate UTF-8 key+value content; a single value also cannot exceed20MiB | Persistent SQLite key/value storage, not a music-file cache. Keys must be1–1024bytes and values strings. `shim/storage.rs:9,16–17,34–42`; `v2.js:39` |
| Byte encode/decode | 32 MiB decoded input/output | Hex representation itself doubles length. `shim/v2_native.rs:5–24` |
| Zlib operations | Compression input/output≤32MiB; decompression input/output≤32MiB | Both compressed input and decompressed output are bounded. Separate from stored-string quota; compression does not remove the post-decompression limit. `shim/mod.rs:124–147,238–244` |
| Page size | Requests1–100items; returned items cannot exceed requested limit | Upstream-specific smaller accepted widths must still be honored by the plugin. `src/v2.rs:28–43,108–111` |
| Continuation cursor | Nonempty string, at most2048UTF-8bytes; cannot repeat unchanged; a continuing page must have items | Account changes invalidate in-flight pages. `src/v2.rs:32–42,96–121` |
| Full playlist import | At most1000pages and100000received entries; overall120s | Received duplicates count toward received-entry cap; final unique count must match advertised page total. `rust/crates/baka-ffi/src/music_input.rs:22–26,61,112–141` |
| Remote plugin/subscription source loading | 10 MiB response;20s request,15s connect timeout; redirect checks | Dart restore/import and Android/iOS local source pickers also admit up to10MiB. Phone import already uses10MiB. This is source text, not music-file capacity. `plugin_source_request.rs:10,51–69,83–100` |
| Logs / timers |2000buffered console lines; JS timer delay clamped1–60000ms | Not a background-daemon scheduling contract. `host.rs:34`; `v2_bridge.js:9` |

## Snapshot restrictions belong to individual templates

There is no one universal client "snapshot limit". All persistent snapshots additionally share the host's20MiB plugin storage quota, even when each snapshot passes its own check.

| Family / path | Actual template restriction |
| --- | --- |
| Internal QQ full playlist | Compact snapshot≤8MiB, retained snapshot values total≤8MiB, at most2snapshots,10minuteTTL; source count≤50000. `D:/Github/Music/LyraMesh/assets/plugins/qq.js:1467–1490,1528–1556,1600–1604` |
| Internal KG command snapshot |≤4MiB per stored snapshot, at most2retained,10minuteTTL; command list/source count≤50000, with an earlier JSON-character-length check16MiB. The4MiB UTF-8 check can bind earlier. `kg.js:2326–2341,2423–2434` |
| Internal Soda/Soda-K collection snapshot |≤4MiB UTF-8 per collection snapshot; native/web/recommendation slots use15minuteTTL and bounded slots. Saved collection pages/lists additionally validate up to10000entries. May evict known other caches to recover the shared quota. `soda.js:1337–1398,1420,1478–1542,3159–3220`; Soda-K analogous. |
| Internal Soda/Soda-K search / artist batch | Native batch≤100items; up to16durable slots,15minuteTTL. Actual saved batch check is≤512KiB UTF-8: code compares the **hex string length** against1048576. This differs from a1MiB raw-byte limit. `soda.js:3601–3645`; Soda-K analogous. |
| Internal KW signed playlist |≤20000source rows; explicit native page count1–200; at most4retained records,15minuteTTL. No separate snapshot byte budget in that helper: the shared host20MiB storage quota can reject the aggregate. `kw.js:1871–1934` |
| Public V2 imported snapshots | Several maintained provider templates cap imported collections at100000entries. Do not infer a universal4/8MiB snapshot quota from internal QQ/KG. HTTP, heap, native import and source limits continue to apply. E.g. `D:/Github/Music/baka-plugins/plugins/v2/kw.js:2424` and sibling import helpers. |

Expiration, cache eviction, changed account/settings/entity/page width, or a changed snapshot revision can invalidate a cursor. That produces an explicit restart/refresh error rather than silently treating a prefix as complete. QQ10minutes or Soda15minutes is not a media playback expiry policy.

## Media and artwork use different paths

| Path | Limit / behavior |
| --- | --- |
| Shared artwork loading |20MiB default and maximum in Dart/native transport/OS publication; smaller caller limits still apply. Byte LRU budget24MiB/72entries. `lib/player/artwork_network.dart:104–108,171–200`; `rust/crates/baka-ffi/src/artwork_request.rs:10,31`; `lib/services/media_artwork_publisher.dart:95` |
| Native direct audio download | Streams chunks into a file using64-bit counters. No16MiB or2GiB file-size cap found in that write loop. This is source evidence, not a tested maximum-file-size guarantee. Special encrypted sources routed through media proxy can encounter its own caps first. `audio_download.rs:460–479` |
| Download timing/concurrency |30s per request/next-chunk wait,20s connect timeout; default2jobs, configurable1–32. Not a30s whole-file download deadline. `audio_download.rs:51–60,367`; `download_store/mod.rs:86`; `download_coordinator.rs:320–323` |
| Managed ordinary playback relay | A single upstream response cannot exceed2GiB, checked by declared length and streamed accumulation. Applies to ordinary managed playback too, not just encrypted sources. Range behavior means this must not be advertised as a uniform whole-file cap for all playback paths. `baka-proxy/src/relay.rs:109,174–179`; `playback.rs:395–398` |
| Media format proxy | Media-length checks2GiB; layout-buffer cap32MiB; maximum1024sessions,30minuteTTL. These are path/session constraints, not a disk-cache allocation. `baka-proxy/src/lib.rs:38–41,325,561` |
| HLS relay | Manifest≤1MiB, up to512links, rewritten output≤2MiB. Managed DASH manifest routing explicitly unimplemented. `relay.rs:6–7,115–116,282` |
| Apple fragmented proxy | Manifest1MiB, init8MiB, fragment/cache budget24MiB, sample1MiB. These refer to parts, not the whole song. `baka-proxy/src/apple/mod.rs:22–25` |
| Original local files | No general2GiB cap found in original-file registration; rejects empty files and lengths above i64::MAX. Native original-source path is distinct from online plugin resolution. `baka-proxy/src/original.rs:24` |
| Online plugin media URLs | Current playback resolution accepts HTTP(S); `file://` and `content://` returned from an online plugin are rejected there. Native local library uses its own resolver. `baka-ffi/src/playback.rs:353–363` |

## Capability restrictions and cache terminology

The current V2 SDK exposes HTTP, bytes, text, crypto, string storage, settings and logging, plus a frozen `sdk.limits` object describing source, response, storage, byte-operation and heap byte capacities. Native policy is centralized in `baka-plugin-host/src/limits.rs`. It has no public filesystem/recursive directory scan/file-write/download-to-file/server/socket-listen API, nor Node require/fs/http/net. `module.exports` is a package export container, not Node compatibility. Source: `baka-plugin-host/src/v2.js:34–42` and `tests/v2_contract.rs:17–30`. The historical Flutter V1 shim at commit6026ef0 also had a module whitelist, not full Node fs/http/net (`shim/js.rs:668–687` in that commit). No original custom-foundation source is available, so its private dependencies are not established.

The native app has a fixed-route loopback media proxy (`baka-proxy/src/lib.rs:142,156–158,489`), but this does not expose a plugin-controlled HTTP server. Ordinary relay/original-source code does not save a heard-song audio file (`relay.rs:1–2`; `original.rs:1–2`; `lib.rs:851–855`). `playback.cacheHit` refers to resolved-source JSON in memory: maximum32entries and45secondTTL (`playback.rs:22–23,44–46,518–523`), not a10GB music cache.

Network operations are also admitted by workspace/operation/account state; a previously obtained permit or cursor does not authorize continuing after revocation. These state checks are separate from size limits.

## Capacity rebalance policy and verification

Source admission is10MiB (previously5), HTTP responses32MiB (previously16), durable string storage20MiB per provider (previously10), byte/zlib operations32MiB (previously16), and the JS heap256MiB (previously128). The stack remains2MiB. These ceilings do not preallocate those amounts. Storage includes UTF-8 keys and values and rejects an over-quota transaction without replacing existing data.

Internal provider snapshot budgets above are unchanged and can be lower than the new host storage quota. Their revision, eviction, completeness and upstream pagination contracts need separate provider changes; increasing the client quota alone does not override them. Native streamed media downloads and the deferred offline foundation request are outside this change.

Validation: plugin-host113passed/2existing ignored; native source HTTP4passed; LX migration25passed/1existing ignored; Flutter source/import/registry/phone/contract21passed against the rebuilt native DLL; iOS shell source checks16passed. Scoped Dart analysis has no errors/warnings and13existing informational diagnostics. Host/source boundary checks include acceptance above previous ceilings and rejection beyond new ceilings. Commands and local review are recorded in the archived `plugin-capacity-rebalance` task. Device memory behavior, Apple compilation and physical-device import remain unverified.
