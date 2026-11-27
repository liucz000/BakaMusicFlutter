# Independent plugin-family API audit

2026-11-28. This is a read-only diagnosis, not a plugin repair or deployment.

## Baselines

| Family | Current checkout | Own legacy baseline |
| --- | --- | --- |
| Internal LyraMesh | `f8d6fa9`, `assets/plugins/*.js` | `2301365^` = `2d240c9e788fffe7461728b73a2acba1202161cf`, same paths |
| Public baka-plugins | `6cfe665`, `plugins/v2/*.js` | `20bfcc9`, `plugins/*.js` |

Compare each family with its own original implementation. Shared catalog
protocols and platform names are not evidence that their upstream request,
authentication or playlist import implementations are interchangeable.

## Confirmed internal differences

### QQ playlist import changed upstream protocol

Legacy internal QQ used GET
`https://i.y.qq.com/qzone-music/fcg-bin/fcg_ucc_getcdinfo_byids_cp.fcg`.
Current internal QQ parses the link in `qq.js:1269`, then uses POST
`https://u.y.qq.com/cgi-bin/musicu.fcg` from `getMusicSheetInfo` at `qq.js:1394`,
with module `music.srfDissInfo.aiDissInfo` and method `uniform_get_Dissinfo`.
The original request is at legacy `qq.js:1120`; its metadata mapping is at
`:1148`. The current mapping starts at `qq.js:1435`.
Private-playlist `tid[uin]` input remains recognized, but its upstream request
has changed. This is a substantive protocol migration, not just an SDK adapter.

The public QQ legacy implementation already used the latter protocol. Its
presence in internal V2 demonstrates convergence away from the internal
baseline; matching endpoint names alone do not prove that code was copied.

The new internal mapping also loses creator, visit count and creation time,
and several old field fallbacks. Identical fixture vocabulary maps
`nickname -> artist`, `visitnum -> playCount`, `ctime * 1000 -> createAt` in the
old implementation; current results omit those fields. Legacy HTTP cover
normalization is also absent in that path.

### KG numeric-code import lost a working response branch

Current `kg.js:2088` still calls the command endpoint, but `resolveLink` retains
only `data.info`, discarding `data.list`. `sharedMembers` at `kg.js:2038` then
requires both the resolved playlist ID and user ID. The old implementation could
consume a complete inline list and enrich it through
`https://gateway.kugou.com/v2/get_res_privilege/lite`; that active helper and
branch were removed.

A deterministic local fixture returns a successful command response containing
`info: {name, count: 1}` and a one-song `list`, without separate share identity.
The old plugin imports one song. Current link resolution succeeds, then
collection enumeration throws `Playlist identity is unavailable`.

Both the internal QQ endpoint replacement and KG lite-endpoint removal were
introduced in `2301365`, the initial V2 rewrite. `414862a` family normalization
did not introduce those removals. Comparing only normalization with the already
rewritten V2 source would miss them.

### KG SSO is a separate finding

The internal anonymous SSO endpoint family (22 catalog endpoints plus three
bootstrap endpoints) remains on
`https://thirdsso.kugou.com/v2/`, including authentication, IP lookup, activation,
catalog search and discovery. Do not conflate the removed playlist-import lite
endpoint with the SSO series. Current SSO initialization is invocation-local,
whereas the legacy module shared its anonymous session: this is a session/cache
lifetime change even when endpoint/signature behavior remains compatible.
The MD5, HMAC-SHA256 and binary/Base64 signature calculations remain equivalent
through the SDK's hexadecimal adapters. The identity generator still emits 48
hexadecimal characters. Current protocol/initialization helpers are at
`kg.js:320` and `:366`, corresponding to legacy `:131` and `:160`.

An additional QQ fixture exposed a provider-boundary pagination inconsistency:
with a declared total of three, one returned song followed by an empty page can
end with `nextCursor: null` before the total is reached. This does not prove
silent persisted data loss: the client import consumer performs its own
total/cursor validation. Retain strict incomplete-import validation when repairing
the original internal protocol.

## Public family recheck

| Area | Finding against public `20bfcc9` |
| --- | --- |
| QQ playlist import | Same public `musicu.fcg` module/method, anonymous request, offsets/count, 500-slot traversal, duplicate detection and accepted inputs. |
| KG imports | Same signed gcid decode, numeric command, complete inline-list/global/user-share branches, resource batches and gateway requests. |
| KG SSO | Neither public legacy nor public V2 has the internal SSO series. Public daily recommendations use their own connection-token flow. |
| KW | Catalog HTTP-to-HTTPS upgrade is the documented public repair; request family remains public. |
| AM, Migu, Bilibili | Endpoint inventory and selected protocol/dispatch paths show no wholesale replacement by internal implementations. Ordinary page-based AM browsing is an intentional V2 adaptation. |

Public reference locations: `plugins/v2/qq.js:1332` (import), `:1399` (playlist
request), `plugins/v2/kg.js:2300` (gcid), `:2321` (numeric import), `:1846`
(global collection), `:2243` and `:2278` (share/resource details).

One additional behavior deviation exists independently in both families:
NetEase chart discovery changed from HTML `/discover/toplist` to JSON
`/api/toplist`. The old heading-based categories are replaced with a single
`排行榜` group (public `plugins/v2/wy.js:1631`; internal
`assets/plugins/wy.js:1283`). This proves grouping loss, not upstream service
failure or cross-family copying.

## Distribution and validation limits

LyraMesh's renderer reads configured `PLUGIN_DIR` templates and changes keys,
QQ tier/identity/qualities and update URLs; it does not restore removed import
branches. Public distribution reads its maintained V2 templates directly;
`plugins/v2/build.cjs` is guarded draft tooling, not the served source.

- Internal focused Node suites: 40 passed, including signed SSO fixtures and the
  current QQ private-playlist path. Additional old/current fixtures expose the
  missing KG branch and QQ metadata differences despite those green tests.
- Public focused suites: 92 passed, zero failed, 10 optional-fixture skips.
  Native distributed loading and QuickJS HTTP pagination ran successfully.
- Public native importer: exactly 250 tracks, one upstream fixture fetch;
  loopback proxy bypass was required for the local test process.
- Read-only URL-path inventory compared all seven templates in each family.
  It omits queries and credentials and cannot establish semantic equivalence.

No production templates were read back in this task. No server state, plugin
source, public distribution or deployment was changed. Fixture results do not
prove current remote availability, account authorization or device playback.

## Repair boundary

Restore the internal QQ request and metadata behavior from internal legacy
source, and restore internal KG complete-list/lite enrichment alongside V2
bounded enumeration. Do not transplant public QQ/KG implementations. Preserve
the separate public packages; treat chart grouping as an independent follow-up.
