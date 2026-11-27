# All-provider own-baseline restoration

2026-11-28. This follows the [diagnostic audit](INDEPENDENT_FAMILY_API_AUDIT.md)
with source repair across both independent plugin repositories.

| Family | Own legacy baseline | Providers | Original callable exports reviewed |
| --- | --- | --- | --- |
| Internal LyraMesh | `2d240c9` (`2301365^`), `assets/plugins` | QQ, KG, WY, KW, JOOX, Soda, Soda-K | 121 |
| Public baka-plugins | `20bfcc9`, `plugins` | AM, QQ, KG, WY, KW, Migu, Bilibili | 109 |

Each original callable is mapped to its V2 route in the corresponding archived
task. The audit compares helper behavior and handler reachability, not only
endpoint inventories. Neither family is used as the other's source of truth.

## Internal repairs

- QQ: original cp.fcg GET/JSONP playlist interface, creator-authorized private
  input and complete metadata restored. Complete responses are stored as bounded,
  expiring native-storage snapshots. Continuations validate snapshot revision.
- KG: complete inline command imports, original lite enrichment and shared/global
  branches restored. Internal SSO paths and signatures remain separate from the
  public gateway implementation; anonymous sessions are reused with expiry.
- WY: original HTML chart groups, pinned tags and search-enrichment fallback.
- KW: original pl3 envelope, signed input parameters and first-page fallback;
  source selection stays pinned during continuation.
- JOOX: original single-track/query/playlist link forms and collection dispatch.
- Soda/Soda-K: reachable recommendation/web playlist fallbacks, source-pinned
  pagination and snapshot-generation validation. Soda-K's own album helper is
  restored instead of a helper belonging to the other provider.

## Public repairs

Public QQ keeps its own musicu.fcg import protocol; public KG retains its own
gateway/import branches without internal SSO. WY restores its own HTML chart
categories; Migu retains the original song-row filtering; Bilibili single-track
imports are reachable from the appropriate V2 routes. Collection adapters respect
kind/type and chart identities, cursor bindings include those identities, and
public audio wrappers retain original quality/ID rules while returning V2 media
objects. Original cache-control metadata is retained where applicable.

Public display authors remain BakaMusic, with upstream attribution preserved.
The existing public KW HTTPS repair is retained. All public templates are 1.0.1
except KW 1.0.2; all internal templates are 1.0.1.

## Intentional V2 adaptations

Original eager arrays are represented by bounded browsing or explicit-import
snapshots. Imports reject incomplete totals, nonadvancing pages and changing
snapshots. SDK primitives replace old npm/host dependencies without restoring a
V1 execution environment. Native storage accepts serialized strings and has a
per-plugin quota; caches expire, are bounded and fail explicitly if unavailable.

## Evidence and limits

Regression fixtures cover restored legacy response alternatives and actual V2
entrypoints. Real lean QuickJS tests exercise HTTP, JSONP, HTML, native crypto and
string storage across host processes. Repository test and independent-review
results are recorded with the implementation commits and archived task records.

Both plugin repositories were pushed: internal repair `f264c41`, public repair
`d236761`. Published all seven shared templates through the admin template API on 2026-11-28. Four production origins passed health/readiness checks, 44 personalized distribution downloads matched their rendered bytes and SHA-256, and seven downloaded variants loaded in the real lean QuickJS host. All three temporary verification credentials were deleted. The server binary remains at 414862a; no service restart was needed. Soda-K raw-template readback and local rendered-host checks passed; its owner-only personalized download was not exercised.
Public Vercel distribution reports the new versions; the Netlify mirror still
reports the previous versions at verification time. No device playback was performed.
Independent upstreams can still fail or require account authorization; source
parity is not a guarantee of current remote availability.
